import 'dart:typed_data';

import 'package:threshold_recovery/src/memory.dart' show trackedBuffers;
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

/// Every buffer in which the SDK put something secret is zero afterwards, except
/// the ones that the caller received. Works on every platform, but only knows
/// about buffers from secretBuffer: memory_test.dart looks for all others.
Future<void> wipeContract() async {
  final identity = demo.demoIdentity(sampleSecret());
  Uint8List wrongKey(Uint8List _) => Uint8List(32);

  Future<List<Uint8List>> split({PublicKeyDeriver? derive}) =>
      ThresholdRecovery.split(
          secret: sampleSecret(),
          threshold: 2,
          total: 3,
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
    'recovery with contradicting files': () async {
      final files = await split();
      zeroize(files.last);
      return recover([files[0], files[1], sampleShare(3, 2, 3, '')]);
    },
    'robust recovery': () async {
      final files = await split();
      zeroize(files.last);
      return robust([files[0], files[1], sampleShare(3, 2, 3, ''), files[0]]);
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
    check(left == 0, '$left buffers are not wiped after $what');
  }
  trackedBuffers.clear();
  print('PASS every secret buffer is wiped');
}
