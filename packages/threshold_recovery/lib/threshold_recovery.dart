/// Serialized v1 shares with mandatory verification against a trusted identity.
library;

import 'dart:typed_data';

import 'engine.dart';

export 'engine.dart'
    show
        CorruptShareException,
        InsufficientSharesException,
        PublicKeyDeriver,
        maxLabelBytes,
        zeroize;

/// The reconstructed key does not match the independently supplied identity.
final class IdentityMismatch implements Exception {}

/// Public fields from a checksum-checked share. They do not prove its origin.
typedef ShareInfo = ({
  int version,
  int index,
  int threshold,
  int total,
  String label
});

abstract final class ThresholdRecovery {
  /// Borrows [file] for inspection. The caller retains ownership.
  static ShareInfo inspect(Uint8List file) {
    final share = RecoveryShare.fromBytes(file);
    try {
      return (
        version: share.formatVersion,
        index: share.shareIndex,
        threshold: share.threshold,
        total: share.totalShares,
        label: share.userLabel
      );
    } finally {
      share.dispose();
    }
  }

  /// Consumes [secret] on every path. The caller owns the returned buffers.
  static Future<List<Uint8List>> split({
    required Uint8List secret,
    required int threshold,
    required int total,
    String label = '',
  }) async {
    final shares = await const RecoveryEngine().splitSecret(
        secret: secret,
        threshold: threshold,
        totalShares: total,
        userLabel: label);
    final files = <Uint8List>[];
    try {
      for (final share in shares) {
        files.add(share.toBytes());
      }
      return List.unmodifiable(files);
    } catch (_) {
      for (final file in files) {
        zeroize(file);
      }
      rethrow;
    } finally {
      for (final share in shares) {
        share.dispose();
      }
    }
  }

  /// Consumes all writable file buffers, even if decoding fails partway.
  /// [expectedPublicKey] is borrowed and must come from outside this share set.
  /// [derivePublicKey] borrows a read-only secret and returns a fresh buffer.
  /// The caller must wipe the result as soon as it is no longer needed.
  static Future<Uint8List> recover({
    required List<Uint8List> files,
    required Uint8List expectedPublicKey,
    required PublicKeyDeriver derivePublicKey,
  }) async {
    final shares = <RecoveryShare>[];
    final engine = RecoveryEngine(derivePublicKey: derivePublicKey);
    Uint8List? secret;
    var transferred = false;
    try {
      final expected = Uint8List.fromList(expectedPublicKey);
      try {
        if (expected.isEmpty)
          throw ArgumentError('Expected a trusted public key');
        if (files.length > 255) throw ArgumentError('Too many shares');
        for (final file in files) {
          shares.add(RecoveryShare.fromBytes(file));
        }
      } finally {
        for (final file in files) {
          zeroize(file);
        }
      }
      secret = await engine.combineShares(shares);
      if (!engine.verifyReconstructedSecret(
          secret.asUnmodifiableView(), expected)) {
        throw IdentityMismatch();
      }
      transferred = true;
      return secret;
    } finally {
      if (!transferred) zeroize(secret);
      for (final share in shares) {
        share.dispose();
      }
    }
  }
}
