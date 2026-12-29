import 'dart:typed_data';

import 'package:threshold_recovery/src/memory.dart' show trackedBuffers;
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

/// Every buffer in which the SDK put something secret is zero afterwards, except
/// the ones that the caller received. Works on every platform, but only knows
/// about buffers from secretBuffer: memory_test.dart looks for all others.
Future<void> wipeContract() async {
  await _wipes(1);
  await _wipes(2);
  trackedBuffers.clear();
  print('PASS every secret buffer is wiped');
}

Future<void> _wipes(int version) async {
  final identity = demo.demoIdentity(sampleSecret());
  Uint8List wrongKey(Uint8List _) => Uint8List(32);

  Future<List<Uint8List>> split({PublicKeyDeriver? derive}) =>
      ThresholdRecovery.split(
          secret: sampleSecret(),
          threshold: 2,
          total: 3,
          formatVersion: version,
          expectedPublicKey: derive == null ? null : identity,
          derivePublicKey: derive);
  Future<Uint8List> recover(List<Uint8List> files,
          {PublicKeyDeriver derive = demo.demoIdentity}) =>
      ThresholdRecovery.recover(
          files: files, expectedPublicKey: identity, derivePublicKey: derive);
  Future<Uint8List> robust(List<Uint8List> files,
          {PublicKeyDeriver derive = demo.demoIdentity}) async =>
      (await ThresholdRecovery.recoverRobust(
              files: files,
              expectedPublicKey: identity,
              derivePublicKey: derive))
          .secret;

  // Changes one point and repairs the checksum. The original is wiped.
  Uint8List forge(Uint8List file) {
    final forged = reseal(file..[file.length - 40] ^= 1);
    zeroize(file);
    return forged;
  }

  final cases = <String, Future<Object?> Function()>{
    'split': split,
    'split of a wrong key': () => split(derive: wrongKey),
    'recovery': () async => recover(await split()),
    'recovery with a wrong key': () async =>
        recover(await split(), derive: wrongKey),
    'recovery with a failing callback': () async =>
        recover(await split(), derive: (_) => throw StateError('Failed')),
    'recovery with an unreadable file': () async =>
        recover([...await split(), Uint8List(3)]),
    'recovery with a damaged file': () async {
      final files = await split();
      files.last[40] ^= 1;
      return recover(files);
    },
    'recovery with a forged file': () async {
      final files = await split();
      zeroize(files[2]);
      return recover([files[0], forge(files[1])]);
    },
    'recovery with contradicting files': () async {
      final files = await split();
      return recover([files[0], files[1], forge(files[2])]);
    },
    'robust recovery': () async {
      final files = await split();
      final copy = Uint8List.fromList(files[0]);
      return robust([files[0], files[1], forge(files[2]), copy]);
    },
    for (final (name, recover) in [('', recover), ('robust ', robust)])
      '${name}recovery with a read-only file': () async {
        final files = await split();
        try {
          return await recover(
              [files[0], files[1], files[2].asUnmodifiableView()]);
        } on ArgumentError {
          // The caller still owns the file that could not be wiped.
          check(wiped(files.take(2)), 'the other files are wiped');
          return files;
        }
      },
    'robust recovery with a wrong key': () async =>
        robust(await split(), derive: wrongKey),
    'inspection': () async {
      final files = await split();
      ThresholdRecovery.inspect(files.first);
      files.first[40] ^= 1;
      try {
        ThresholdRecovery.inspect(files.first);
      } on CorruptShareException {
        return files;
      }
      return null;
    },
  };
  for (final MapEntry(key: what, value: run) in cases.entries) {
    trackedBuffers.clear();
    try {
      switch (await run()) {
        case final Uint8List secret:
          zeroize(secret);
        case final List<Uint8List> files:
          files.forEach(zeroize);
        case _:
          throw StateError('A damaged file was accepted');
      }
    } on Exception catch (_) {
      // Some cases are meant to fail.
    } on StateError catch (error) {
      check(error.message == 'Failed', '$error');
    }
    check(trackedBuffers.isNotEmpty, 'buffers of $what are tracked');
    final left = trackedBuffers.where((buffer) => !wiped([buffer])).length;
    check(left == 0,
        '$left buffers are not wiped after $what in format $version');
  }
}
