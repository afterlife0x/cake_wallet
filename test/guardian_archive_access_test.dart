import 'dart:io';
import 'dart:typed_data';

import 'package:cake_backup/backup.dart' as backup;
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_archive.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opening and exporting Guardians need only Cake's own authentication of the
/// Guardians screen (its PIN, or Cake's biometrics): no device owner prompt on
/// Android, and on iOS a Secure
/// Enclave key that needs no Face ID. Archives sealed by the first iOS key
/// (Face ID at every use) open once with that prompt and are sealed again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // GuardianDeviceAuth (local_auth on Android) prompts through this channel.
  const localAuthChannel = 'dev.flutter.pigeon.local_auth_android.LocalAuthApi.authenticate';
  const password = 'synthetic password';

  // The fake Secure Enclave "seals" by prefixing the key's marker byte.
  const currentKey = 0xC2;
  const legacyKey = 0xC1;
  const currentVersion = 0x48;
  const legacyVersion = 0x47;

  late Directory root;
  late List<String> guardianCalls;
  late int deviceOwnerPrompts;
  late bool legacyKeyPresent;
  late int protectFailures;
  late List<CakeShare> shares;
  late List<Uint8List> expectedShares;

  Uint8List unmark(int key, Object? arguments) {
    final data = arguments as Uint8List;
    if (data.isEmpty || data.first != key) throw PlatformException(code: 'guardian_storage');
    return Uint8List.fromList(data.sublist(1));
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('guardian-access-test-');
    guardianCalls = [];
    deviceOwnerPrompts = 0;
    legacyKeyPresent = true;
    protectFailures = 0;
    shares = await const CakeRecoveryEngine().splitSecret(
        secret: Uint8List(32)..[0] = 7, threshold: 3, totalShares: 3, userLabel: 'fixture');
    expectedShares = shares.map((s) => s.toBytes()).toList();
    messenger.setMockMethodCallHandler(guardianChannel, (call) async {
      guardianCalls.add(call.method);
      switch (call.method) {
        case 'seal':
          return Uint8List.fromList([currentKey, ...(call.arguments as Uint8List)]);
        case 'open':
          return unmark(currentKey, call.arguments);
        case 'openLegacy':
          deviceOwnerPrompts++; // The first key requires Face ID or the passcode.
          if (!legacyKeyPresent) throw PlatformException(code: 'guardian_storage');
          return unmark(legacyKey, call.arguments);
        case 'retireLegacyKey':
          legacyKeyPresent = false;
          return null;
        case 'protectArchive':
          if (protectFailures > 0) {
            protectFailures--;
            throw PlatformException(code: 'guardian_storage');
          }
          return null;
        case 'authorize':
          deviceOwnerPrompts++;
          return true;
      }
      throw PlatformException(code: 'unexpected', message: call.method);
    });
    messenger.setMockMessageHandler(localAuthChannel, (message) async {
      deviceOwnerPrompts++;
      return null;
    });
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(guardianChannel, null);
    messenger.setMockMessageHandler(localAuthChannel, null);
    for (final share in shares) {
      share.dispose();
    }
    await root.delete(recursive: true);
  });

  GuardianRoster roster() =>
      GuardianRoster({'threshold': 3}, shares.map((s) => s.toBytes()).toList());

  Future<File> archiveFile(String wallet, {String type = 'monero'}) async {
    final directory = await Directory('${root.path}/$type/$wallet').create(recursive: true);
    return File('${directory.path}/${GuardianArchive.fileName}');
  }

  GuardianArchive archiveAt(File file) =>
      GuardianArchive(file, password: password, directPassword: false);

  Future<void> expectReadable(GuardianArchive archive) async {
    final loaded = (await archive.read())!;
    try {
      expect(loaded.metadata, {'threshold': 3});
      expect(loaded.shares, expectedShares);
    } finally {
      loaded.dispose();
    }
  }

  /// An archive as the first iOS key sealed it.
  Future<void> writeLegacySealed(File file) async {
    final data = roster();
    final encoded = data.encode();
    data.dispose();
    await file.writeAsBytes([legacyVersion, legacyKey, ...encoded], flush: true);
  }

  /// Opens and seals again, as WalletKeysViewModel.readGuardianArchive does.
  Future<void> migrate(GuardianArchive archive) async {
    final loaded = (await archive.read())!;
    try {
      expect(await archive.needsMigration(), isTrue);
      await archive.write(loaded);
    } finally {
      loaded.dispose();
    }
  }

  group('Android', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);

    test('opens with the wallet password and no device owner prompt', () async {
      final archive = archiveAt(await archiveFile('wallet'));
      final data = roster();
      await archive.write(data);
      data.dispose();
      expect((await archive.file.readAsBytes()).first, backup.highEntropyVersion);

      // Without a screen lock local_auth cannot ask; opening must not depend on it.
      await expectReadable(archive);
      expect(await archive.needsMigration(), isFalse);
      expect(deviceOwnerPrompts, 0);
      expect(guardianCalls, isEmpty);
    });

    test('rejects a Secure Enclave archive and never touches the iOS keys', () async {
      final file = await archiveFile('wallet');
      await writeLegacySealed(file);
      await expectLater(archiveAt(file).read(), throwsFormatException);
      await GuardianArchive.retireLegacyKeyIfUnused(root);
      expect(guardianCalls, isEmpty);
      expect(deviceOwnerPrompts, 0);
    });
  });

  group('iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);

    test('the current key seals and opens without any prompt', () async {
      final archive = archiveAt(await archiveFile('wallet'));
      final data = roster();
      await archive.write(data);
      data.dispose();
      final stored = await archive.file.readAsBytes();
      expect(stored.take(2), [currentVersion, currentKey]);
      expect(guardianCalls, ['seal', 'protectArchive']);

      guardianCalls.clear();
      await expectReadable(archive);
      expect(guardianCalls, ['open', 'protectArchive']);
      expect(await archive.needsMigration(), isFalse);
      expect(deviceOwnerPrompts, 0);
    });

    test('an archive of the first key opens once with the prompt, then needs none', () async {
      final archive = archiveAt(await archiveFile('wallet'));
      await writeLegacySealed(archive.file);

      await migrate(archive);
      expect(deviceOwnerPrompts, 1);
      expect(guardianCalls, ['openLegacy', 'protectArchive', 'seal', 'protectArchive']);
      expect((await archive.file.readAsBytes()).first, currentVersion);
      expect(await archive.needsMigration(), isFalse);

      guardianCalls.clear();
      legacyKeyPresent = false; // Removing the passcode no longer matters.
      await expectReadable(archive);
      expect(guardianCalls, ['open', 'protectArchive']);
      expect(deviceOwnerPrompts, 1);
    });

    test('a password archive from an older build opens without a prompt and migrates', () async {
      final file = await archiveFile('wallet');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final data = roster();
      await archiveAt(file).write(data);
      data.dispose();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

      final archive = archiveAt(file);
      await migrate(archive);
      expect(guardianCalls, ['protectArchive', 'seal', 'protectArchive']);
      expect(deviceOwnerPrompts, 0);
      expect((await file.readAsBytes()).first, currentVersion);
      await expectReadable(archive);
    });

    test('the first key is deleted only once no archive needs it', () async {
      final first = archiveAt(await archiveFile('first'));
      final second = archiveAt(await archiveFile('second', type: 'zcash'));
      await writeLegacySealed(first.file);
      await writeLegacySealed(second.file);
      // Wallet directories without an archive and loose files are ignored.
      await Directory('${root.path}/monero/empty').create();
      await File('${root.path}/monero/stray.txt').writeAsString('x');

      await GuardianArchive.retireLegacyKeyIfUnused(root);
      expect(guardianCalls, isNot(contains('retireLegacyKey')));

      await migrate(first);
      await GuardianArchive.retireLegacyKeyIfUnused(root);
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
      expect(legacyKeyPresent, isTrue);

      await migrate(second);
      await GuardianArchive.retireLegacyKeyIfUnused(root);
      expect(guardianCalls.where((m) => m == 'retireLegacyKey'), hasLength(1));
      expect(legacyKeyPresent, isFalse);
      await expectReadable(first);
      await expectReadable(second);
    });

    test('an archive staged by an interrupted rename keeps the first key', () async {
      final stage = await Directory('${root.path}/monero/.guardians-rename-test').create(recursive: true);
      await writeLegacySealed(File('${stage.path}/${GuardianArchive.fileName}'));
      await GuardianArchive.retireLegacyKeyIfUnused(root);
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
      expect(legacyKeyPresent, isTrue);
    });

    test('an unreadable archive keeps the first key', () async {
      final file = await archiveFile('locked');
      await writeLegacySealed(file);
      await Process.run('chmod', ['000', file.path]);
      try {
        await GuardianArchive.retireLegacyKeyIfUnused(root);
      } finally {
        await Process.run('chmod', ['600', file.path]);
      }
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
      expect(legacyKeyPresent, isTrue);
    });

    test('a wallet directory that cannot be listed keeps the first key', () async {
      final file = await archiveFile('hidden');
      await writeLegacySealed(file);
      await Process.run('chmod', ['000', file.parent.path]);
      try {
        expect(await file.exists(), isFalse); // Looks absent, as File.exists reports.
        await GuardianArchive.retireLegacyKeyIfUnused(root);
      } finally {
        await Process.run('chmod', ['700', file.parent.path]);
      }
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
      expect(legacyKeyPresent, isTrue);
      expect((await file.readAsBytes()).first, legacyVersion);
    });

    test('a wallets root that cannot be checked keeps the first key', () async {
      final parent = await Directory('${root.path}/container').create();
      await Directory('${parent.path}/wallets').create();
      await Process.run('chmod', ['000', parent.path]);
      try {
        await GuardianArchive.retireLegacyKeyIfUnused(Directory('${parent.path}/wallets'));
      } finally {
        await Process.run('chmod', ['700', parent.path]);
      }
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
    });

    test('a link in place of a wallet directory keeps the first key', () async {
      // The scan does not follow links; it must not read their absence as "no archive".
      final wallets = await Directory('${root.path}/wallets/monero').create(recursive: true);
      final target = await Directory('${root.path}/elsewhere').create();
      await writeLegacySealed(File('${target.path}/${GuardianArchive.fileName}'));
      await Link('${wallets.path}/linked').create(target.path);
      await GuardianArchive.retireLegacyKeyIfUnused(wallets.parent);
      expect(guardianCalls, isNot(contains('retireLegacyKey')));
    });

    test('protection that failed after saving is completed at the next opening', () async {
      final archive = archiveAt(await archiveFile('wallet'));
      final data = roster();
      protectFailures = 1;
      await expectLater(archive.write(data), throwsA(isA<PlatformException>()));
      data.dispose();
      // Already sealed by the current key, so no migration would rewrite it.
      expect(await archive.needsMigration(), isFalse);

      guardianCalls.clear();
      await expectReadable(archive);
      expect(guardianCalls, ['open', 'protectArchive']);

      // A failure at opening is not fatal: the content is sealed either way.
      protectFailures = 1;
      await expectReadable(archive);
    });

    test('with no wallets left the first key is deleted', () async {
      await GuardianArchive.retireLegacyKeyIfUnused(Directory('${root.path}/missing'));
      expect(guardianCalls, ['retireLegacyKey']);
    });
  });
}
