import "dart:convert";
import "dart:math" show Random;
import "dart:typed_data";

import "choices.dart";
import "exceptions.dart";
import "gf256.dart";
import "hedged_random.dart";
import "memory.dart" as memory;
import "oaep.dart";
import "sha256.dart";

part "facade.dart";
part "recovery_share.dart";

typedef _Allocate = Uint8List Function(int length);

// Working copies live in memory.secretBuffer. What the host receives does not:
// that memory is freed when the isolate that made it ends, even if the buffer
// was passed on to another one. _release makes the ordinary copy to hand out.

/// Largest UTF-8 label accepted for new shares. A share with this label still
/// fits one version 40 level-Q QR code once encoded as padded Base64url.
const maxLabelBytes = 1094;

/// Derives the public key from a borrowed, read-only copy of the secret and
/// returns a fresh buffer owned by the engine.
typedef PublicKeyDeriver = Uint8List Function(Uint8List secret);

final class RecoveryEngine {
  final PublicKeyDeriver? derivePublicKey;
  const RecoveryEngine({this.derivePublicKey});

  static void zeroize(Uint8List? buffer) => memory.zeroize(buffer);

  /// Consumes a writable secret, including on validation failure.
  ///
  /// The shares are read back and must rebuild the secret before it is wiped.
  /// With [expectedPublicKey] the secret must also match that identity, which
  /// catches a wrong key now instead of on the day of the recovery.
  ///
  /// Use [formatVersion] 1 only while some reader does not know format 2 yet.
  Future<List<RecoveryShare>> splitSecret({
    required Uint8List secret,
    required int threshold,
    required int totalShares,
    required String userLabel,
    Uint8List? expectedPublicKey,
    int formatVersion = 2,
  }) async =>
      memory.withSteadyTiming(() => _split(secret, threshold, totalShares,
          userLabel, expectedPublicKey, formatVersion, Uint8List.new));

  List<RecoveryShare> _split(
    Uint8List secret,
    int threshold,
    int totalShares,
    String userLabel,
    Uint8List? expectedPublicKey,
    int formatVersion,
    _Allocate allocate,
  ) {
    if (!_isWritable(secret)) {
      throw ArgumentError("The secret must be writable: splitting consumes it");
    }
    Uint8List? payload;
    Uint8List? opened;
    Uint8List? fragments;
    HedgedRandom? random;
    final result = <RecoveryShare>[];
    var transferred = false;
    try {
      if (secret.length != 32 || !_validParameters(threshold, totalShares)) {
        throw ArgumentError(
          "Expected 32 bytes and 2 <= threshold <= totalShares <= 255",
        );
      }
      if (formatVersion != 1 && formatVersion != 2) {
        throw ArgumentError("Unsupported share version");
      }
      if (_isZero(secret)) {
        throw ArgumentError(
          "The secret is all zeros. Splitting wipes its input, so copy the key "
          "again before another attempt",
        );
      }
      final label = utf8.encode(userLabel);
      // Every newly generated share must fit one printable level-Q QR.
      if (label.length > maxLabelBytes || _decodeLabel(label) != userLabel) {
        throw ArgumentError(
          "Label must be valid Unicode within $maxLabelBytes UTF-8 bytes",
        );
      }
      if (expectedPublicKey != null &&
          !verifyReconstructedSecret(secret, expectedPublicKey)) {
        throw const IdentityMismatch();
      }
      // Public, so it must not depend on the secret even if the generator is bad.
      final system = Random.secure();
      final backupId = Uint8List(formatVersion == 1 ? 0 : 16);
      for (var i = 0; i < backupId.length; i++) {
        backupId[i] = system.nextInt(256);
      }
      for (var i = 1; i <= totalShares; i++) {
        result.add(RecoveryShare._(formatVersion, i, threshold, totalShares,
            backupId, userLabel, allocate));
      }
      final size = _pointBytes(formatVersion);
      random = HedgedRandom(secret, result.first._context, system);
      payload = memory.secretBuffer(size);
      result.first._seal(secret, random, payload);
      fragments = memory.secretBuffer(size * totalShares);
      sharePoints(payload, threshold, totalShares, random.nextByte, fragments);
      for (final (i, share) in result.indexed) {
        share._bytes.setRange(0, size, fragments, i * size);
        share._hashInto(share._checksum);
        if (!share._survivesSerialization()) {
          throw StateError("A share did not read back correctly");
        }
      }
      opened = memory.secretBuffer(32);
      if (!pointsEncode(payload, threshold, totalShares, fragments) ||
          !result.last._open(payload, opened) ||
          !_equal(opened, secret)) {
        throw StateError("The shares do not rebuild the secret");
      }
      transferred = true;
      return result;
    } finally {
      random?.dispose();
      zeroize(payload);
      zeroize(opened);
      zeroize(fragments);
      if (!transferred) {
        for (final share in result) {
          share.dispose();
        }
      }
      zeroize(secret);
    }
  }

  /// Consumes every supplied share, even duplicates, extras and invalid sets.
  Future<Uint8List> combineShares(List<RecoveryShare> shares) async =>
      memory.withSteadyTiming(() => _release(_combine(shares)));

  Uint8List _combine(List<RecoveryShare> shares) {
    Uint8List? points;
    Uint8List? payload;
    Uint8List? result;
    var transferred = false;
    try {
      if (shares.isEmpty) throw const InsufficientSharesException();
      // Check even extra points before selecting a reconstruction subset.
      for (final (position, share) in shares.indexed) {
        if (!share._intact) throw CorruptShareException(position);
      }
      final first = shares.first;
      final indices = <int>{};
      for (final (position, share) in shares.indexed) {
        if (!share._sameSet(first)) throw IncompatibleSharesException(position);
        if (!indices.add(share.shareIndex)) {
          throw DuplicateShareException(position);
        }
      }
      final t = first.threshold;
      if (shares.length < t) {
        throw InsufficientSharesException(t, shares.length);
      }
      final size = first._bytes.length;
      points = memory.secretBuffer(t * size);
      final interpolation = _gather(shares.take(t), points);
      // Every supplied share must lie on the same polynomial, including shares
      // beyond the reconstruction threshold that callers may retain for export.
      for (final share in shares.skip(t)) {
        if (!_agrees(share, interpolation, points)) {
          throw const CorruptShareException();
        }
      }
      payload = memory.secretBuffer(size);
      interpolation.evaluate(points, payload);
      result = memory.secretBuffer(32);
      if (!first._open(payload, result)) throw const CorruptShareException();
      transferred = true;
      return result;
    } finally {
      for (final share in shares) {
        share.dispose();
      }
      zeroize(points);
      zeroize(payload);
      if (!transferred) zeroize(result);
    }
  }

  /// Recovers although some shares are damaged, forged, repeated or from
  /// another backup, as long as enough good ones remain. Only the identity
  /// decides, so [derivePublicKey] must be configured. An exception from it
  /// counts as a mismatch, because wrong candidates may not be valid keys.
  ///
  /// The secret is always right. [rejected] lists the positions that do not fit
  /// it, which is a hint and not a proof. One forged share cannot shift the blame,
  /// but two or more can cancel out, by chance or on purpose, and make an honest
  /// share look wrong. Honest shares beyond the threshold make that unlikely.
  /// Looks at [maxAttempts] combinations of each backup at most. By default these
  /// are all of them for up to 16 shares, and 2000 for more. Consumes every
  /// share.
  Future<({Uint8List secret, List<int> rejected})> combineRobust(
    List<RecoveryShare> shares,
    Uint8List expectedPublicKey, {
    int? maxAttempts,
  }) async =>
      memory.withSteadyTiming(
          () => _combineRobust(shares, expectedPublicKey, maxAttempts));

  ({Uint8List secret, List<int> rejected}) _combineRobust(
    List<RecoveryShare> shares,
    Uint8List expectedPublicKey,
    int? maxAttempts,
  ) {
    try {
      if (derivePublicKey == null) {
        throw UnsupportedError("Configure a chain-specific public-key deriver");
      }
      if (expectedPublicKey.isEmpty) {
        throw ArgumentError("Expected a trusted public key");
      }
      final sets = <List<int>>[];
      for (final (position, share) in shares.indexed) {
        if (!share._intact) continue;
        final set = sets.where((s) => shares[s.first]._sameSet(share));
        set.isEmpty ? sets.add([position]) : set.first.add(position);
      }
      sets.sort((a, b) => b.length - a.length);
      var needed = 0;
      var supplied = 0;
      var enough = false;
      var untried = false;
      for (final set in sets) {
        // An exact copy adds nothing and is not suspicious.
        final members = <int>[];
        for (final position in set) {
          if (!members.any((m) => shares[m]._sameAs(shares[position]))) {
            members.add(position);
          }
        }
        final t = shares[set.first].threshold;
        final distinct = {for (final m in members) shares[m].shareIndex}.length;
        if (distinct < t) {
          if (distinct > supplied) (needed, supplied) = (t, distinct);
          continue;
        }
        enough = true;
        // Sixteen shares have at most 12,870 combinations. Larger sets need more
        // work for each one, and forged files must not keep the host busy.
        final limit = maxAttempts ?? (members.length <= 16 ? 12870 : 2000);
        final (:secret, :group) =
            _search(shares, members, t, expectedPublicKey, limit);
        if (secret != null) {
          return (
            secret: _release(secret),
            rejected: [
              for (final (position, share) in shares.indexed)
                if (!share._intact ||
                    !group.any((g) => shares[g]._sameAs(share)))
                  position,
            ],
          );
        }
        untried |= group.isEmpty && combinations(members.length, t) > limit;
      }
      if (enough) throw IdentityMismatch(untried: untried);
      if (supplied == 0) throw const InsufficientSharesException();
      throw InsufficientSharesException(needed, supplied);
    } finally {
      for (final share in shares) {
        share.dispose();
      }
    }
  }

  /// Shares on one polynomial support each other. Tries the best supported
  /// secret first, so honest shares win whenever they are the largest group.
  /// Without a match the group is empty, or holds all the shares if they agree
  /// and there is nothing else to try.
  ({Uint8List? secret, List<int> group}) _search(
    List<RecoveryShare> shares,
    List<int> members,
    int t,
    Uint8List expectedPublicKey,
    int maxAttempts,
  ) {
    final first = shares[members.first];
    final size = first._bytes.length;
    final points = memory.secretBuffer(t * size);
    final payload = memory.secretBuffer(size);
    final secret = memory.secretBuffer(32);
    var found = false;

    bool matches(List<int> chosen) {
      _gather([for (final c in chosen) shares[c]], points)
          .evaluate(points, payload);
      if (!first._open(payload, secret)) return false;
      try {
        return found = verifyReconstructedSecret(secret, expectedPublicKey);
      } catch (_) {
        return false;
      }
    }

    try {
      final groups = <String, List<int>>{};
      for (final pick in choices(members.length, t, maxAttempts)) {
        final chosen = [for (final i in pick) members[i]];
        if ({for (final c in chosen) shares[c].shareIndex}.length < t) continue;
        final line = _gather([for (final c in chosen) shares[c]], points);
        // Shares of format 2 show by themselves whether they belong together.
        line.evaluate(points, payload);
        if (!first._open(payload, secret)) continue;
        final agreeing = [
          for (final m in members)
            if (chosen.contains(m) || _agrees(shares[m], line, points)) m,
        ];
        final key = agreeing.join(",");
        if (groups.containsKey(key)) continue;
        groups[key] = agreeing;
        // Two polynomials share fewer than t points, so no group can be larger
        // than one of this size. No need to look at the other combinations.
        if (agreeing.length * 2 >= members.length + t) {
          if (matches(agreeing.sublist(0, t))) {
            return (secret: secret, group: agreeing);
          }
          if (agreeing.length == members.length) {
            return (secret: null, group: agreeing);
          }
          groups[key] = const [];
        }
      }
      for (var size = members.length; size >= t; size--) {
        for (final group in groups.values.where((g) => g.length == size)) {
          if (matches(group.sublist(0, t))) {
            return (secret: secret, group: group);
          }
        }
      }
      return (secret: null, group: const []);
    } finally {
      zeroize(points);
      zeroize(payload);
      if (!found) zeroize(secret);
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
    // Lend a copy: a callback that keeps or returns its argument must not be
    // able to change or wipe the secret itself.
    final lent = memory.secretCopy(secret);
    Uint8List? derived;
    try {
      derived = derive(lent.asUnmodifiableView());
      return _equal(derived, expectedPublicKey);
    } finally {
      zeroize(lent);
      try {
        zeroize(derived);
      } on UnsupportedError {
        // A read-only public key. There is nothing secret left in it.
      }
    }
  }
}

/// Wipes a working buffer after copying it to memory that the host may keep.
Uint8List _release(Uint8List buffer) {
  final copy = Uint8List.fromList(buffer);
  memory.zeroize(buffer);
  return copy;
}

/// Copies the chosen points and prepares their interpolation.
Interpolation _gather(Iterable<RecoveryShare> shares, Uint8List points) {
  final xs = Uint8List(shares.length);
  for (final (i, share) in shares.indexed) {
    xs[i] = share.shareIndex;
    points.setAll(i * share._bytes.length, share._bytes);
  }
  return Interpolation(xs);
}

bool _agrees(RecoveryShare share, Interpolation line, Uint8List points) {
  final predicted = memory.secretBuffer(share._bytes.length);
  try {
    line.evaluate(points, predicted, at: share.shareIndex);
    return _equal(predicted, share._bytes);
  } finally {
    memory.zeroize(predicted);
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

bool _isWritable(Uint8List buffer) {
  try {
    if (buffer.isNotEmpty) buffer[0] = buffer[0];
    return true;
  } on UnsupportedError {
    return false;
  }
}

bool _isZero(Uint8List bytes) {
  var bits = 0;
  for (final byte in bytes) {
    bits |= byte;
  }
  return bits == 0;
}

bool _validParameters(int t, int n) => 2 <= t && t <= n && n <= 255;
