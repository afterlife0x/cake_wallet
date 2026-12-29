import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:threshold_recovery/engine.dart' as engine;
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

final _identity = demo.demoIdentity(sampleSecret());

Uint8List _copy(Uint8List bytes) => Uint8List.fromList(bytes);

var _version = 1;

/// Every share claims to belong to the same backup unless [id] differs.
Uint8List _share(int index, int threshold, int total, String label,
        {int tag = 0, int id = 0}) =>
    sampleShare(index, threshold, total, label,
        tag: tag, id: id, version: _version);

Future<Uint8List> _recover(List<Uint8List> files,
        {PublicKeyDeriver derive = demo.demoIdentity}) =>
    ThresholdRecovery.recover(
        files: files, expectedPublicKey: _identity, derivePublicKey: derive);

Future<void> hostileContract() async {
  for (_version in [1, 2]) {
    await _damagedFiles();
    await _foreignShares();
    await _misuse();
    await _rawEngine();
    await _robustRecovery();
  }
  await _formatTwo();
  _messages();
  print('PASS hostile input, misuse and robust recovery');
}

Future<void> _damagedFiles() async {
  final good = [for (var i = 1; i <= 3; i++) _share(i, 2, 3, 'ab')];
  // Any changed byte is noticed, and the error names the file.
  for (var offset = 0; offset < good[1].length; offset++) {
    final files = good.map(_copy).toList();
    files[1][offset] ^= 1 + offset % 255;
    final position = switch (
        await rejects<Exception>('byte $offset', () => _recover(files))) {
      MalformedShareException e => e.position,
      CorruptShareException e => e.position,
      final other => throw StateError('byte $offset: $other'),
    };
    check(position == 1 && wiped(files), 'byte $offset');
    final file = _copy(good[1])..[offset] ^= 1 + offset % 255;
    await rejects<Exception>(
        'inspect byte $offset', () async => ThresholdRecovery.inspect(file));
  }
  for (var length = 0; length < good[1].length; length++) {
    await rejects<FormatException>(
        'first $length bytes',
        () async => ThresholdRecovery.inspect(
            Uint8List.sublistView(good[1], 0, length)));
  }
  await rejects<FormatException>(
      'trailing byte',
      () async =>
          ThresholdRecovery.inspect(Uint8List.fromList([...good[1], 0])));
  // Impossible headers fail even with a correct checksum. Index zero would
  // let a forged share choose the recovered secret by itself.
  final v = _version;
  final backup = List.filled(v == 1 ? 0 : 16, 5);
  final payload = List.filled(v == 1 ? 32 : 97, 7);
  ThresholdRecovery.inspect(shareFile([v, 1, 2, 3, ...backup], [], payload));
  for (final head in [
    [0, 1, 2, 3], [3 - v, 1, 2, 3], [3, 1, 2, 3], [255, 1, 2, 3], // version
    [v, 0, 2, 3], [v, 4, 2, 3], [v, 255, 2, 3], // index
    [v, 1, 0, 3], [v, 1, 1, 3], [v, 1, 4, 3], [v, 1, 2, 1], // threshold
  ]) {
    await rejects<FormatException>(
        'header $head',
        () async => ThresholdRecovery.inspect(
            shareFile([...head, ...backup], [], payload)));
  }
  for (final label in [
    [0xff],
    [0xc0, 0x80],
    [0xed, 0xa0, 0x80],
    [0xe9, 0x9b],
  ]) {
    await rejects<FormatException>(
        'label $label',
        () async => ThresholdRecovery.inspect(
            shareFile([v, 1, 2, 3, ...backup], label, payload)));
  }
}

/// Older hosts catch ArgumentError and new ones Exception. Both must compile.
void _catchable(ArgumentError old, Exception current) {}

Future<void> _foreignShares() async {
  for (final (what, other) in [
    ('threshold', _share(3, 3, 3, 'a')),
    ('total', _share(3, 2, 4, 'a')),
    ('label', _share(3, 2, 3, 'b')),
  ]) {
    final files = [
      _share(1, 2, 3, 'a'),
      _share(2, 2, 3, 'a'),
      other,
    ];
    final error =
        await rejects<IncompatibleSharesException>(what, () => _recover(files));
    _catchable(error, error);
    check(error.position == 2, '$what is blamed on the right file');
    check(wiped(files), '$what cleanup');
  }
  final twice = [
    _share(1, 2, 3, 'a'),
    _share(2, 2, 3, 'a'),
    _share(1, 2, 3, 'a'),
  ];
  final error = await rejects<DuplicateShareException>(
      'repeated index', () => _recover(twice));
  _catchable(error, error);
  check(error.position == 2, 'repeated index position');
  final few = await rejects<InsufficientSharesException>(
      'too few', () => _recover([_share(1, 3, 5, '')]));
  check(few.needed == 3 && few.supplied == 1, 'too few counts');
  await rejects<InsufficientSharesException>('none', () => _recover([]));
  await rejects<ArgumentError>(
      'too many files',
      () => _recover(
          [for (var i = 0; i < 256; i++) _share(1 + i % 3, 2, 3, '')]));
  // Two backups with the same label, and one share forged for this backup.
  // Format 1 only notices at the identity.
  for (final (what, id) in [('mixed', 1), ('forged', 0)]) {
    final error = await rejects<Exception>(
        what,
        () => _recover(
            [_share(1, 2, 3, ''), _share(2, 2, 3, '', tag: 1, id: id)],
            derive: _version == 1 ? demo.demoIdentity : _notCalled));
    check(
        switch (error) {
          IdentityMismatch _ => _version == 1,
          IncompatibleSharesException e =>
            _version == 2 && id == 1 && e.position == 1,
          CorruptShareException e =>
            _version == 2 && id == 0 && e.position == null,
          _ => false,
        },
        '$what in format $_version: $error');
  }
}

Uint8List _notCalled(Uint8List _) => throw StateError('Unexpected derivation');

Future<void> _misuse() async {
  // Splitting wipes its input. Using the same buffer again must not produce
  // a valid backup of the zero key.
  final key = sampleSecret();
  await ThresholdRecovery.split(secret: key, threshold: 2, total: 3);
  await rejects<ArgumentError>('consumed secret',
      () => ThresholdRecovery.split(secret: key, threshold: 3, total: 5));
  await rejects<ArgumentError>(
      'read-only secret',
      () => ThresholdRecovery.split(
          secret: sampleSecret().asUnmodifiableView(), threshold: 2, total: 3));
  await rejects<UnsupportedError>('read-only buffer',
      () async => zeroize(Uint8List(4).asUnmodifiableView()));
  final files = [
    _share(1, 2, 3, ''),
    _share(2, 2, 3, '').asUnmodifiableView(),
    _share(3, 2, 3, ''),
  ];
  await rejects<ArgumentError>('read-only file', () => _recover(files));
  check(wiped([files[0], files[2]]), 'the writable files are still wiped');

  // The identity can be checked before any share exists.
  for (final right in [true, false]) {
    final secret = sampleSecret();
    if (!right) secret[31] ^= 1;
    Future<void> split() => ThresholdRecovery.split(
        secret: secret,
        threshold: 2,
        total: 3,
        expectedPublicKey: _identity,
        derivePublicKey: demo.demoIdentity);
    right ? await split() : await rejects<IdentityMismatch>('wrong key', split);
    check(wiped([secret]), 'secret consumed');
  }
  final secret = sampleSecret();
  final error = await rejects<ArgumentError>(
      'deriver without identity',
      () => ThresholdRecovery.split(
          secret: secret,
          threshold: 2,
          total: 3,
          derivePublicKey: demo.demoIdentity));
  check(
      '$error'.contains('expectedPublicKey'), 'the missing argument is named');
  check(wiped([secret]), 'secret consumed without identity');
  // Limits apply before any file is read.
  for (final (files, expected) in [
    ([Uint8List(1)], Uint8List(0)),
    ([for (var i = 0; i < 256; i++) Uint8List(1)], _identity),
  ]) {
    for (final recover in [
      ThresholdRecovery.recover,
      ThresholdRecovery.recoverRobust,
    ]) {
      await rejects<ArgumentError>(
          'limits',
          () => recover(
              files: files,
              expectedPublicKey: expected,
              derivePublicKey: demo.demoIdentity));
    }
  }

  // A public key of another length never matches, not even as a prefix.
  for (final length in [0, 1, 31, 33]) {
    final other = Uint8List(length)..setAll(0, _identity.take(length));
    final error = await rejects<IdentityMismatch>(
        '$length derived bytes',
        () => _recover([_share(1, 2, 3, ''), _share(2, 2, 3, '')],
            derive: (_) => _copy(other)));
    check(!error.untried, 'nothing was left to try');
  }

  // A callback that returns or keeps its argument cannot damage the secret.
  Uint8List? kept;
  final result = await ThresholdRecovery.recover(
      files: [_share(1, 2, 3, ''), _share(2, 2, 3, '')],
      expectedPublicKey: sampleSecret(),
      derivePublicKey: (secret) => kept = secret);
  check(same(result, sampleSecret()), 'returned argument');
  check(wiped([kept!]), 'kept argument');
  await rejects<UnsupportedError>(
      'callback writing to the secret',
      () => _recover([_share(1, 2, 3, ''), _share(2, 2, 3, '')],
          derive: (secret) => secret..[0] = 1));
}

Future<void> _rawEngine() async {
  const plain = engine.RecoveryEngine();
  final shares = await plain.splitSecret(
      secret: sampleSecret(), threshold: 2, totalShares: 2, userLabel: 'x');
  final file = shares.first.toBytes();
  shares.first.dispose();
  check(wiped([shares.first.shareBytes, shares.first.checksum]), 'dispose');
  await rejects<engine.CorruptShareException>(
      'disposed share', () async => shares.first.toBytes());
  final error = await rejects<engine.CorruptShareException>(
      'disposed share', () => plain.combineShares([shares.last, shares.first]));
  check(error.position == 1, 'disposed position');
  check(wiped([shares.last.shareBytes]), 'combining consumes the shares');
  check(engine.RecoveryShare.fromBytes(file).shareIndex == 1, 'reload');
  for (final (secret, expected) in [
    (Uint8List(31), _identity),
    (sampleSecret(), Uint8List(0)),
  ]) {
    await rejects<ArgumentError>(
        'key sizes',
        () async =>
            const engine.RecoveryEngine(derivePublicKey: demo.demoIdentity)
                .verifyReconstructedSecret(secret, expected));
  }
  await rejects<UnsupportedError>('no deriver',
      () async => plain.verifyReconstructedSecret(sampleSecret(), _identity));
  await rejects<UnsupportedError>(
      'no deriver', () => plain.combineRobust([], _identity));
  const verified = engine.RecoveryEngine(derivePublicKey: demo.demoIdentity);
  final three = [
    for (var i = 1; i <= 3; i++)
      engine.RecoveryShare.fromBytes(_share(i, 2, 3, '')),
  ];
  three[1].dispose();
  final robust = await verified.combineRobust(three, _identity);
  check(same(robust.secret, sampleSecret()) && same(robust.rejected, [1]),
      'a disposed share is rejected');
  check(wiped([for (final share in three) share.shareBytes]),
      'robust recovery consumes the shares');
  final two = [
    for (var i = 1; i <= 2; i++)
      engine.RecoveryShare.fromBytes(_share(i, 2, 3, '')),
  ];
  two[1].dispose();
  await rejects<InsufficientSharesException>('a disposed share does not count',
      () => verified.combineRobust(two, _identity));
  await rejects<ArgumentError>(
      'no identity', () => verified.combineRobust([], Uint8List(0)));
}

Future<void> _robustRecovery() async {
  Future<({Uint8List secret, List<int> rejected})> robust(List<Uint8List> files,
          {int? maxAttempts, PublicKeyDeriver derive = demo.demoIdentity}) =>
      ThresholdRecovery.recoverRobust(
          files: files,
          expectedPublicKey: _identity,
          derivePublicKey: derive,
          maxAttempts: maxAttempts);

  final damage = <String, Uint8List Function(int)>{
    // Offsets that do not themselves form a polynomial through zero.
    'forged': (i) => _share(i, 3, 5, '', tag: [17, 3, 250, 99, 128][i - 1]),
    'damaged': (i) => _share(i, 3, 5, '')..[20] ^= 4,
    'foreign': (i) => _share(i, 2, 5, 'other', tag: 3),
    'junk': (i) => Uint8List(i),
  };
  // Three of five: every choice of up to two bad files, of every kind.
  for (var mask = 0; mask < 32; mask++) {
    final bad = [
      for (var i = 0; i < 5; i++)
        if ((mask >> i).isOdd) i,
    ];
    for (final entry in damage.entries) {
      final files = [
        for (var i = 0; i < 5; i++)
          bad.contains(i) ? entry.value(i + 1) : _share(i + 1, 3, 5, ''),
      ];
      if (bad.length <= 2) {
        final result = await robust(files);
        check(same(result.secret, sampleSecret()), '${entry.key} $bad secret');
        check(same(result.rejected, bad), '${entry.key} $bad blame');
      } else {
        await rejects<Exception>('${entry.key} $bad', () => robust(files));
      }
      check(wiped(files), '${entry.key} $bad cleanup');
    }
  }

  // Four forgers who agree with each other against four honest guardians.
  var derivations = 0;
  Uint8List counting(Uint8List secret) {
    derivations++;
    // Real key libraries refuse some candidates.
    if (secret[0] != 0) throw ArgumentError('Not a valid key');
    return demo.demoIdentity(secret);
  }

  final colluding = await robust([
    for (var i = 1; i <= 4; i++) _share(i, 3, 8, '', tag: 9),
    for (var i = 5; i <= 8; i++) _share(i, 3, 8, ''),
  ], derive: counting);
  check(same(colluding.secret, sampleSecret()), 'colluding forgers');
  check(same(colluding.rejected, [0, 1, 2, 3]), 'colluding blame');
  // Five groups of four lie on a common polynomial in this case. Format 2 drops
  // the three that are neither the honest nor the forged backup.
  check(derivations == (_version == 1 ? 5 : 2), 'derivations: $derivations');

  // With only three honest shares two forgers can cancel each other out. They
  // may shift the blame, never the secret.
  final cancelling = await robust([
    _share(2, 3, 5, '', tag: 9),
    _share(3, 3, 5, '', tag: 9),
    for (final i in [1, 4, 5]) _share(i, 3, 5, ''),
  ]);
  check(same(cancelling.secret, sampleSecret()), 'cancelling forgers');

  // The largest possible group is tried without looking any further.
  derivations = 0;
  await robust([
    _share(1, 3, 5, '', tag: 1),
    for (var i = 2; i <= 5; i++) _share(i, 3, 5, ''),
  ], derive: counting);
  check(derivations == 1, 'the largest group goes first');
  final small = [
    for (final i in [1, 2]) _share(i, 2, 5, 'other', tag: 1)
  ];
  final big = [
    for (final i in [1, 2, 3]) _share(i, 3, 5, '')
  ];
  for (final files in [
    [...small, ...big],
    [...big, ...small],
  ]) {
    derivations = 0;
    await robust([...files.map(_copy)], derive: counting);
    check(derivations == 1, 'the largest backup goes first');
  }
  derivations = 0;
  final foreign = await rejects<IdentityMismatch>(
      'consistent but foreign',
      () => robust([for (var i = 1; i <= 5; i++) _share(i, 3, 5, '', tag: 1)],
          derive: counting));
  check(derivations == 1 && !foreign.untried, 'no repeated derivations');
  // Four agree and one does not, which leaves six other combinations.
  derivations = 0;
  await rejects<IdentityMismatch>(
      'foreign and forged',
      () => robust([
            for (final i in [1, 2, 4, 8, 16])
              _share(i, 3, 16, '', tag: i == 16 ? 2 : 1),
          ], derive: counting));
  check(derivations == (_version == 1 ? 7 : 1),
      'foreign and forged: $derivations');
  // Good files of another wallet are the usual mistake. As they all agree, one
  // attempt settles it, however many combinations there are.
  derivations = 0;
  final large = await rejects<IdentityMismatch>(
      'large foreign set',
      () => robust([
            for (var i = 1; i <= 255; i++) _share(i, 100, 255, '', tag: 1),
          ], derive: counting));
  check(derivations == 1 && !large.untried, 'large foreign set');

  // The same file twice is harmless. Two versions of one index are not.
  derivations = 0;
  final repeated = await robust([
    _share(2, 2, 3, '', tag: 5),
    _share(2, 2, 3, ''),
    _share(1, 2, 3, ''),
    _share(1, 2, 3, ''),
  ], derive: counting);
  check(same(repeated.rejected, [0]), 'repeated files');
  check(derivations <= 2, 'two versions of one index are never combined');
  final few = await rejects<InsufficientSharesException>('same share only',
      () => robust([_share(1, 2, 3, ''), _share(1, 2, 3, '')]));
  check(few.needed == 2 && few.supplied == 1, 'distinct count');
  final none = await rejects<InsufficientSharesException>(
      'nothing readable', () => robust([Uint8List(3), Uint8List(0)]));
  check(none.needed == null && none.supplied == null, 'no counts');

  // Large sets use random combinations instead of listing them all.
  final random = await robust([
    for (var i = 1; i <= 60; i++)
      _share(i, 30, 60, '', tag: i == 7 || i == 41 ? i : 0),
  ]);
  check(same(random.rejected, [6, 40]), 'large set');
  List<Uint8List> oneForged() => [
        _share(1, 2, 3, '', tag: 1),
        _share(2, 2, 3, ''),
        _share(3, 2, 3, ''),
      ];
  for (final limit in [0, 2, 3]) {
    // Three combinations exist. The error says when some were left out.
    final error = await rejects<IdentityMismatch>('attempt limit',
        () => robust(oneForged(), maxAttempts: limit, derive: (s) => _wrong));
    check(error.untried == limit < 3, 'limit $limit');
  }
  await robust(oneForged(), maxAttempts: 3);

  // Points without any relation, in a file that belongs to the same backup.
  Uint8List unrelated(int i, int t, int n) => shareFile(
      [_version, i, t, n, if (_version == 2) ...List.filled(16, 90)],
      const [],
      [
        for (var part = 0; part < 4; part++) ...sha256.convert([i, part]).bytes,
      ].sublist(0, _version == 1 ? 32 : 97));
  // By default every combination of 16 files is tried: here only the last one
  // is right. Larger sets have a limit, or forged files could stall the host.
  derivations = 0;
  final last = await robust([
    for (var i = 1; i <= 8; i++) unrelated(i, 8, 16),
    for (var i = 9; i <= 16; i++) _share(i, 8, 16, ''),
  ], derive: counting);
  check(same(last.secret, sampleSecret()), 'half of 16 files forged');
  check(same(last.rejected, [0, 1, 2, 3, 4, 5, 6, 7]), 'half of 16 blame');
  check(derivations == (_version == 1 ? 12870 : 1),
      'every combination of 16 files');
  derivations = 0;
  final stopped = await rejects<IdentityMismatch>(
      'too few good files of 17',
      () => robust([
            for (var i = 1; i <= 9; i++) unrelated(i, 9, 17),
            for (var i = 10; i <= 17; i++) _share(i, 9, 17, ''),
          ], derive: counting));
  check(stopped.untried && derivations <= 2000, 'limit for larger sets');
}

/// What only format 2 can notice, always without deriving a key.
Future<void> _formatTwo() async {
  final first = await ThresholdRecovery.split(
      secret: sampleSecret(), threshold: 2, total: 3, label: 'same');
  final second = await ThresholdRecovery.split(
      secret: sampleSecret(), threshold: 2, total: 3, label: 'same');
  final ids = [
    for (final file in [...first, ...second])
      ThresholdRecovery.inspect(file).backupId!,
  ];
  check(ids.toSet().length == 2 && ids.take(3).toSet().length == 1,
      'one ID for each backup');
  // Every possible byte, because a random ID can hide a mistake.
  final shown = [
    for (var from = 0; from < 256; from += 16)
      ThresholdRecovery.inspect(reseal(sampleShare(1, 2, 3, '', version: 2)
            ..setAll(4, [for (var i = 0; i < 16; i++) from + i])))
          .backupId!,
  ].join();
  const digits = '0123456789abcdef';
  check(
      shown ==
          [
            for (final a in digits.split(''))
              for (final b in digits.split('')) '$a$b'
          ].join(),
      'ID in hexadecimal');
  check(ThresholdRecovery.inspect(sampleShare(1, 2, 3, '')).backupId == null,
      'no ID in format 1');

  // A header that was changed in every file is noticed, although the files agree
  // with each other and have correct checksums.
  for (final offset in [2, 3, for (var i = 4; i < 20; i++) i, 22, 25]) {
    final changed = [
      for (final file in first)
        () {
          final body = file.sublist(0, file.length - 32)..[offset] ^= 1;
          return shareFile(
              body.sublist(0, 20), body.sublist(22, 26), body.sublist(26));
        }(),
    ];
    // Threshold two becomes three, so that change needs one more file.
    final error = await rejects<CorruptShareException>(
        'header byte $offset',
        () => _recover(changed.take(offset == 2 ? 3 : 2).toList(),
            derive: _notCalled));
    check(error.position == null, 'header byte $offset position');
  }
  // Versions never mix.
  final error = await rejects<IncompatibleSharesException>(
      'both formats',
      () => _recover([
            sampleShare(1, 2, 3, '', version: 2),
            sampleShare(2, 2, 3, ''),
          ]));
  check(error.position == 1, 'both formats position');
}

final _wrong = Uint8List(32);

/// Messages say what to look at and hold nothing from the files or the key.
void _messages() {
  for (final (error, text) in <(Object, String)>[
    (const InsufficientSharesException(), 'no shares'),
    (const InsufficientSharesException(3, 2), '2 of 3 required shares'),
    (const CorruptShareException(), 'contradict each other'),
    (const CorruptShareException(4), 'position 4'),
    (const MalformedShareException('Invalid share header', 5), 'position 5'),
    (IncompatibleSharesException(6), 'position 6'),
    (DuplicateShareException(7), 'position 7'),
    (const IdentityMismatch(), 'does not match'),
    (const IdentityMismatch(untried: true), 'not tried'),
  ]) {
    check('$error'.contains(text), '$error');
  }
}
