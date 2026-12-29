// What the SDK returns must stay valid after the isolate that made it has ended.
// Hosts often work in another isolate to keep the user interface responsive.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:threshold_recovery/engine.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

final _malloc = (Platform.isWindows
        ? DynamicLibrary.open('msvcrt.dll')
        : DynamicLibrary.process())
    .lookupFunction<Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)>('malloc');

/// Overwrites native memory that was freed, as any other code would do.
void _reuseFreedMemory() {
  for (final size in [32, 70, 97, 151]) {
    for (var i = 0; i < 40; i++) {
      _malloc(size).asTypedList(size).fillRange(0, size, 0xee);
    }
  }
}

Future<T> _elsewhere<T>(Future<T> Function() body) async {
  final result = await Isolate.run(body);
  _reuseFreedMemory();
  return result;
}

Future<void> main() async {
  final identity = demo.demoIdentity(sampleSecret());
  const engine = RecoveryEngine(derivePublicKey: demo.demoIdentity);
  List<Uint8List> files() =>
      [for (var i = 1; i <= 3; i++) sampleShare(i, 2, 3, '')];
  List<RecoveryShare> shares() => [...files().map(RecoveryShare.fromBytes)];

  for (var round = 0; round < 20; round++) {
    final made = await _elsewhere(() => ThresholdRecovery.split(
        secret: sampleSecret(), threshold: 2, total: 3));
    final read = await _elsewhere(() async => shares());
    final split = await _elsewhere(() => engine.splitSecret(
        secret: sampleSecret(), threshold: 2, totalShares: 3, userLabel: ''));
    final parts = await _elsewhere(
        () async => [shares().first.shareBytes, shares().first.checksum]);
    check(same([...parts[0], ...parts[1]], sampleShare(1, 2, 3, '').sublist(6)),
        'parts of a share');
    final backups = [
      made,
      [for (final share in read) share.toBytes()],
      [for (final share in split) share.toBytes()],
    ];
    for (final (which, backup) in backups.indexed) {
      final secret = await ThresholdRecovery.recover(
          files: backup,
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity);
      check(same(secret, sampleSecret()), 'backup $which');
    }
    final secrets = [
      await _elsewhere(() => ThresholdRecovery.recover(
          files: files(),
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity)),
      (await _elsewhere(() => ThresholdRecovery.recoverRobust(
              files: files(),
              expectedPublicKey: identity,
              derivePublicKey: demo.demoIdentity)))
          .secret,
      await _elsewhere(() => engine.combineShares(shares())),
      (await _elsewhere(() => engine.combineRobust(shares(), identity))).secret,
    ];
    for (final (which, secret) in secrets.indexed) {
      check(same(secret, sampleSecret()), 'secret $which');
    }
  }
  print('PASS results outlive the isolate that made them');
}
