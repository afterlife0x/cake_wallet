/// Offline Shamir secret sharing of 32-byte wallet secrets over GF(256).
library;

import "dart:convert";
import "dart:math" show Random;
import "dart:typed_data";

import "package:crypto/crypto.dart" show sha256;
import "package:threshold_recovery/src/memory.dart" as memory;

export "src/memory.dart" show zeroize;

part "src/recovery_share.dart";
part "src/shamir_gf256.dart";

/// Largest UTF-8 label accepted for new shares. A share with this label still
/// fits one version 40 level-Q QR code once encoded as padded Base64url.
const maxLabelBytes = 1175;

final class InsufficientSharesException implements Exception {}

final class CorruptShareException implements Exception {}

/// The adapter returns a fresh public-key buffer owned by the engine.
typedef PublicKeyDeriver = Uint8List Function(Uint8List secret);

final class RecoveryEngine {
  final PublicKeyDeriver? derivePublicKey;
  const RecoveryEngine({this.derivePublicKey});

  static void zeroize(Uint8List? buffer) => memory.zeroize(buffer);

  /// Consumes a writable secret, including on validation failure.
  Future<List<RecoveryShare>> splitSecret({
    required Uint8List secret,
    required int threshold,
    required int totalShares,
    required String userLabel,
  }) async {
    Uint8List? fragments;
    final result = <RecoveryShare>[];
    var transferred = false;
    try {
      if (secret.length != 32 || !_validParameters(threshold, totalShares)) {
        throw ArgumentError(
          "Expected 32 bytes and 2 <= threshold <= totalShares <= 255",
        );
      }
      final label = utf8.encode(userLabel);
      // Every newly generated share must fit one printable level-Q QR.
      if (label.length > maxLabelBytes || _decodeLabel(label) != userLabel) {
        throw ArgumentError(
          "Label must be valid Unicode within 1175 UTF-8 bytes",
        );
      }
      fragments = Uint8List(32 * totalShares);
      _split(secret, threshold, totalShares, fragments);
      zeroize(secret);
      for (var i = 0; i < totalShares; i++) {
        final share = RecoveryShare._(i + 1, threshold, totalShares, userLabel);
        result.add(share);
        share._bytes.setRange(0, 32, fragments, i * 32);
        share._hashInto(share._checksum);
      }
      transferred = true;
      return result;
    } finally {
      zeroize(secret);
      zeroize(fragments);
      if (!transferred) {
        for (final share in result) {
          share.dispose();
        }
      }
    }
  }

  /// Consumes every supplied share, even duplicates, extras and invalid sets.
  Future<Uint8List> combineShares(List<RecoveryShare> shares) async {
    Uint8List? points;
    Uint8List? result;
    var transferred = false;
    try {
      if (shares.isEmpty) throw InsufficientSharesException();
      // Check even extra points before selecting a reconstruction subset.
      for (final share in shares) {
        share._validate();
      }
      final first = shares.first;
      final indices = <int>{};
      for (final share in shares) {
        if (share.threshold != first.threshold ||
            share.totalShares != first.totalShares ||
            share.formatVersion != first.formatVersion ||
            share.userLabel != first.userLabel ||
            !indices.add(share.shareIndex)) {
          throw ArgumentError("Incompatible shares or duplicate index");
        }
      }
      final t = first.threshold;
      if (shares.length < t) throw InsufficientSharesException();
      final xs = Uint8List(t);
      points = Uint8List(t * 32);
      for (var i = 0; i < t; i++) {
        xs[i] = shares[i].shareIndex;
        points.setRange(i * 32, (i + 1) * 32, shares[i]._bytes);
      }
      final interpolation = _Interpolation(xs);
      // Every supplied share must lie on the same polynomial, including shares
      // beyond the reconstruction threshold that callers may retain for export.
      if (shares.length > t) {
        final predicted = Uint8List(32);
        try {
          for (var i = t; i < shares.length; i++) {
            interpolation.evaluate(points, predicted, at: shares[i].shareIndex);
            if (!_equal(predicted, shares[i]._bytes))
              throw CorruptShareException();
          }
        } finally {
          zeroize(predicted);
        }
      }
      result = Uint8List(32);
      interpolation.evaluate(points, result);
      transferred = true;
      return result;
    } finally {
      for (final share in shares) {
        share.dispose();
      }
      zeroize(points);
      if (!transferred) zeroize(result);
    }
  }

  bool verifyReconstructedSecret(
    Uint8List secret,
    Uint8List expectedPublicKey,
  ) {
    if (secret.length != 32 || expectedPublicKey.isEmpty) {
      throw ArgumentError("Invalid key size");
    }
    final derive = derivePublicKey;
    if (derive == null) {
      throw UnsupportedError("Configure a chain-specific public-key deriver");
    }
    Uint8List? derived;
    try {
      derived = derive(secret);
      return _equal(derived, expectedPublicKey);
    } finally {
      zeroize(derived);
    }
  }
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  var difference = 0;
  for (var i = 0; i < a.length; i++) {
    difference |= a[i] ^ b[i];
  }
  return difference == 0;
}

bool _validParameters(int t, int n) => 2 <= t && t <= n && n <= 255;
