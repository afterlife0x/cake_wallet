import 'dart:async';
import 'dart:io';

import 'package:cake_wallet/core/backup_workspace.dart';
import 'package:cake_wallet/core/backup_service_v3.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('backup-security-test-'));
  tearDown(() async => root.delete(recursive: true));

  test('backup service remains available', () {
    expect(BackupServiceV3.chunkSize, greaterThan(0));
  });
  test('success and failure remove plaintext and preserve encrypted output', () async {
    final exported = await Directory('${root.path}/${BackupWorkspace.exportName}').create();
    final output =
        await File('${exported.path}/encrypted.zip').writeAsString('synthetic ciphertext');
    for (final fail in [false, true]) {
      Future<void> operation() => BackupWorkspace.run<void>(root, (stage) async {
            await File('${stage.path}/plaintext').writeAsString('synthetic secret');
            if (fail) throw StateError('injected failure');
          });
      if (fail) {
        await expectLater(operation(), throwsStateError);
      } else {
        await operation();
      }
      expect(await Directory('${root.path}/${BackupWorkspace.workName}').list().isEmpty, isTrue);
      expect(await output.readAsString(), 'synthetic ciphertext');
    }
  });
  test('concurrent operations own distinct workspaces', () async {
    final firstReady = Completer<void>();
    final release = Completer<void>();
    late String firstPath;
    final first = BackupWorkspace.run<void>(root, (stage) async {
      firstPath = stage.path;
      firstReady.complete();
      await release.future;
      expect(await stage.exists(), isTrue);
    });
    await firstReady.future;
    await BackupWorkspace.run<void>(root, (stage) async {
      expect(stage.path, isNot(firstPath));
    });
    release.complete();
    await first;
  });
  test('startup removes interrupted plaintext and retains legacy exports', () async {
    final old = await Directory('${root.path}/~_BACKUP_TMP').create();
    final encrypted = await File('${old.path}/backup.zip').writeAsString('ciphertext');
    await File('${old.path}/backup.tmp.zip').writeAsString('plaintext');
    final work = await Directory('${root.path}/${BackupWorkspace.workName}/operation-old')
        .create(recursive: true);
    await File('${work.path}/decrypted.zip').writeAsString('plaintext');
    await BackupWorkspace.cleanInterrupted(root);
    expect(await work.exists(), isFalse);
    expect(await File('${old.path}/backup.tmp.zip').exists(), isFalse);
    expect(await encrypted.exists(), isTrue);
    expect(BackupWorkspace.excludes(work.path), isTrue);
    expect(BackupWorkspace.excludes(encrypted.path), isTrue);
    expect(BackupWorkspace.excludes('${root.path}/wallets/wallet'), isFalse);
  });
}
