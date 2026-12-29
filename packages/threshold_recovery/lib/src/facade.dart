part of "engine.dart";

/// Public fields from a checksum-checked share. They do not prove its origin.
/// Anyone can write the label: escape control and direction characters and
/// limit its length before showing it. All files of one backup have the same
/// [backupId]. It is null in format 1, which cannot tell backups apart.
typedef ShareInfo = ({
  int version,
  int index,
  int threshold,
  int total,
  String label,
  String? backupId
});

abstract final class ThresholdRecovery {
  /// Borrows [file] for inspection. The caller retains ownership.
  static ShareInfo inspect(Uint8List file) {
    final share = RecoveryShare._parse(file, memory.secretBuffer);
    try {
      return (
        version: share.formatVersion,
        index: share.shareIndex,
        threshold: share.threshold,
        total: share.totalShares,
        label: share.userLabel,
        backupId: share.backupId
      );
    } finally {
      share.dispose();
    }
  }

  /// Consumes [secret] on every path. The caller owns the returned buffers.
  ///
  /// Pass [expectedPublicKey] with [derivePublicKey] to refuse a secret that
  /// does not belong to the wallet before any share leaves the device.
  ///
  /// Use [formatVersion] 1 only while some reader does not know format 2 yet.
  static Future<List<Uint8List>> split({
    required Uint8List secret,
    required int threshold,
    required int total,
    String label = '',
    Uint8List? expectedPublicKey,
    PublicKeyDeriver? derivePublicKey,
    int formatVersion = 2,
  }) async {
    if (derivePublicKey != null && expectedPublicKey == null) {
      memory.zeroize(secret);
      throw ArgumentError('derivePublicKey needs an expectedPublicKey');
    }
    final engine = RecoveryEngine(derivePublicKey: derivePublicKey);
    final shares = memory.withSteadyTiming(() => engine._split(
        secret,
        threshold,
        total,
        label,
        expectedPublicKey,
        formatVersion,
        memory.secretBuffer));
    final files = <Uint8List>[];
    try {
      for (final share in shares) {
        files.add(share.toBytes());
      }
      return List.unmodifiable(files);
    } catch (_) {
      for (final file in files) {
        memory.zeroize(file);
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
  ///
  /// Every supplied share must be good. See [recoverRobust] otherwise.
  static Future<Uint8List> recover({
    required List<Uint8List> files,
    required Uint8List expectedPublicKey,
    required PublicKeyDeriver derivePublicKey,
  }) async {
    final shares = <RecoveryShare>[];
    final engine = RecoveryEngine(derivePublicKey: derivePublicKey);
    Uint8List? secret;

    try {
      final expected = Uint8List.fromList(expectedPublicKey);
      try {
        _checkInputs(files, expected);
        for (final (position, file) in files.indexed) {
          shares.add(_parse(file, position));
        }
      } finally {
        _consume(files);
      }
      return memory.withSteadyTiming<Uint8List>(() {
        final found = secret = engine._combine(shares);
        if (!engine.verifyReconstructedSecret(found, expected)) {
          throw const IdentityMismatch();
        }
        return Uint8List.fromList(found);
      });
    } finally {
      memory.zeroize(secret);
      for (final share in shares) {
        share.dispose();
      }
    }
  }

  /// Like [recover], but succeeds while enough good shares remain, so one
  /// damaged file or dishonest guardian cannot block a recovery.
  ///
  /// The secret is always right. [rejected] lists the positions in [files] that
  /// do not fit it, which is a hint and not a proof. One forged file cannot shift
  /// the blame, but two or more can cancel out, by chance or on purpose, and make
  /// an honest one look wrong. Honest files beyond the threshold make that
  /// unlikely. An exception from [derivePublicKey] counts as a mismatch.
  ///
  /// Looks at [maxAttempts] combinations of each backup at most, and may derive
  /// a public key for each. By default these are all of them for up to 16 files,
  /// and 2000 for more. See [IdentityMismatch.untried].
  static Future<({Uint8List secret, List<int> rejected})> recoverRobust({
    required List<Uint8List> files,
    required Uint8List expectedPublicKey,
    required PublicKeyDeriver derivePublicKey,
    int? maxAttempts,
  }) async {
    final shares = <RecoveryShare>[];
    final positions = <int>[];
    final rejected = <int>[];
    try {
      final expected = Uint8List.fromList(expectedPublicKey);
      try {
        _checkInputs(files, expected);
        for (final (position, file) in files.indexed) {
          try {
            shares.add(_parse(file, position));
            positions.add(position);
          } on Exception {
            rejected.add(position);
          }
        }
      } finally {
        _consume(files);
      }
      final result = await RecoveryEngine(derivePublicKey: derivePublicKey)
          .combineRobust(shares, expected, maxAttempts: maxAttempts);
      rejected.addAll(result.rejected.map((i) => positions[i]));
      return (secret: result.secret, rejected: rejected..sort());
    } finally {
      for (final share in shares) {
        share.dispose();
      }
    }
  }

  static void _checkInputs(List<Uint8List> files, Uint8List expected) {
    if (expected.isEmpty) throw ArgumentError('Expected a trusted public key');
    if (files.length > 255) throw ArgumentError('Too many shares');
  }

  static RecoveryShare _parse(Uint8List file, int position) {
    try {
      return RecoveryShare._parse(file, memory.secretBuffer);
    } on CorruptShareException {
      throw CorruptShareException(position);
    } on FormatException catch (error) {
      throw MalformedShareException(error.message, position);
    }
  }

  /// Wipes every buffer it can before reporting one that is read-only.
  static void _consume(List<Uint8List> files) {
    var readOnly = false;
    for (final file in files) {
      try {
        memory.zeroize(file);
      } on UnsupportedError {
        readOnly = true;
      }
    }
    if (readOnly) {
      throw ArgumentError('Files must be writable: recovery consumes them');
    }
  }
}
