// Synthetic wallet only. Exports one share per supported transport (encrypted
// file, unprotected file and encrypted QR) and restores through the real UI.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_file.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_qr.dart';
import 'package:cake_wallet/di.dart';
import 'package:cake_wallet/generated/i18n.dart';
import 'package:cake_wallet/locales/locale.dart';
import 'package:cake_wallet/store/settings_store.dart';
import 'package:cake_wallet/themes/core/theme_store.dart';
import 'package:cake_wallet/themes/utils/theme_list.dart';
import 'package:cake_wallet/src/screens/guardian_recovery/guardian_recovery_page.dart';
import 'package:cake_wallet/view_model/guardian_backup_view_model.dart';
import 'package:cake_wallet/view_model/restore/restore_wallet.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

const _filePassphrase = 'file-passphrase-2026';
const _qrPassphrase = 'qr-passphrase-different-2026';

class _Settings extends Mock implements SettingsStore {}

class _Themes extends Mock implements ThemeStore {}

class _FakeFilePicker extends FilePicker with MockPlatformInterfaceMixin {
  _FakeFilePicker(this.files);
  final List<PlatformFile> files;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult(files);
}

/// PBKDF2 and recovery run as real async work; pump until the expected UI appears.
Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  // Bounded by wall time, not iterations, so a loaded CI machine still passes.
  final deadline = DateTime.now().add(const Duration(minutes: 2));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsOneWidget);
}

/// Guardians hold shares of both formats.
final _formats = ValueVariant<int>({1, 2});

void main() {
  final spendKey = Uint8List(32)..[0] = 1;
  final address = Monero.fromPrivateSpendKey(spendKey).primaryAddress;

  setUpAll(() {
    // BasePage reads the background image from the settings store.
    final settings = _Settings();
    when(() => settings.backgroundImage).thenReturn('');
    if (!getIt.isRegistered<SettingsStore>()) getIt.registerSingleton<SettingsStore>(settings);
    final themes = _Themes();
    when(() => themes.currentTheme).thenReturn(ThemeList.lightTheme);
    if (!getIt.isRegistered<ThemeStore>()) getIt.registerSingleton<ThemeStore>(themes);
  });

  test('export keeps raw shares raw and encrypts only with a passphrase', () async {
    final shares = await GuardianKeys.split(
        threshold: 3,
        count: 5,
        height: 7,
        moneroSpend: '01${'00' * 31}',
        moneroAddress: address);
    Uint8List? raw, encrypted;
    try {
      raw = await GuardianShareFile.export(shares[0]);
      expect(GuardianShareFile.isEncrypted(raw), isFalse);
      expect(raw.first, 1, reason: 'unprotected exports stay CakeShare v1');
      encrypted = await GuardianShareFile.export(shares[0], passphrase: _filePassphrase);
      expect(GuardianShareFile.isEncrypted(encrypted), isTrue);
      await expectLater(GuardianShareFile.decrypt(encrypted, 'wrong-passphrase-2026'),
          throwsA(isA<GuardianSharePassphraseException>()));
      final damaged = Uint8List.fromList(encrypted)..[5] ^= 1;
      await expectLater(
          GuardianShareFile.decrypt(damaged, _filePassphrase), throwsA(isA<FormatException>()));
    } finally {
      zeroize(raw);
      zeroize(encrypted);
      for (final share in shares) {
        share.dispose();
      }
    }
  });

  testWidgets('export dialog: passphrase is optional and validated when chosen', (tester) async {
    ({String? passphrase})? result;
    var closed = false;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: S.delegate.supportedLocales,
      locale: const Locale('en'),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showGuardianExportProtection(context);
            closed = true;
          },
          child: const Text('export'),
        ),
      ),
    ));

    // Protected by default: a short passphrase is rejected in place.
    await tester.tap(find.text('export'));
    await tester.pumpAndSettle();
    expect(find.text('Protect with a passphrase'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('guardian_export_passphrase')), 'short');
    await tester.enterText(find.byKey(const ValueKey('guardian_export_passphrase_repeat')), 'short');
    await tester.tap(find.byKey(const ValueKey('guardian_export_continue')));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    expect(find.textContaining('Use at least 12 characters and repeat'), findsOneWidget);

    await tester.enterText(
        find.byKey(const ValueKey('guardian_export_passphrase')), _filePassphrase);
    await tester.enterText(
        find.byKey(const ValueKey('guardian_export_passphrase_repeat')), _filePassphrase);
    await tester.tap(find.byKey(const ValueKey('guardian_export_continue')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result?.passphrase, _filePassphrase);

    // Unchecking hides the fields, warns, and returns no passphrase.
    closed = false;
    await tester.tap(find.text('export'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('guardian_export_encrypt_checkbox')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('guardian_export_passphrase')), findsNothing);
    expect(find.textContaining('Without a passphrase'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('guardian_export_continue')));
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(result, isNotNull);
    expect(result!.passphrase, isNull);
  });

  testWidgets('restores from an encrypted file, a raw file and an encrypted QR', (tester) async {
    final format = _formats.currentValue!;
    late Directory dir;
    late String qrText;
    await tester.runAsync(() async {
      final shares = await GuardianKeys.split(
          threshold: 3,
          count: 5,
          height: 3141592,
          moneroSpend: '01${'00' * 31}',
          moneroAddress: address,
          formatVersion: format);
      dir = await Directory.systemTemp.createTemp('guardian-mixed-');
      try {
        final encryptedFile =
            await GuardianShareFile.export(shares[0], passphrase: _filePassphrase);
        final rawFile = await GuardianShareFile.export(shares[2]);
        final encryptedQr = await GuardianShareFile.export(shares[4], passphrase: _qrPassphrase);
        await File('${dir.path}/guardian-1.cake').writeAsBytes(encryptedFile);
        await File('${dir.path}/guardian-3.cake').writeAsBytes(rawFile);
        // The QR carries the same Base64url text that generateQrPng encodes.
        qrText = base64Url.encode(encryptedQr);
        expect((await GuardianShareQr.png(encryptedQr)).take(4), [0x89, 0x50, 0x4e, 0x47]);
        for (final bytes in [encryptedFile, rawFile, encryptedQr]) {
          zeroize(bytes);
        }
      } finally {
        for (final share in shares) {
          share.dispose();
        }
      }
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    FilePicker.platform = _FakeFilePicker([
      for (final name in ['guardian-1.cake', 'guardian-3.cake'])
        PlatformFile(
            name: name,
            path: '${dir.path}/$name',
            size: File('${dir.path}/$name').lengthSync()),
    ]);

    RestoredWallet? restored;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: S.delegate.supportedLocales,
      locale: const Locale('en'),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            restored = await Navigator.of(context).push<RestoredWallet>(MaterialPageRoute(
                builder: (_) =>
                    GuardianRecoveryPage(GuardianBackupViewModel(), scanQr: (_) async => qrText)));
          },
          child: const Text('restore'),
        ),
      ),
    ));
    await tester.tap(find.text('restore'));
    await tester.pumpAndSettle();
    expect(find.text('If a share is protected, Cake asks for its passphrase.'), findsOneWidget);

    Future<void> pumpUntil(Finder finder) => _pumpUntil(tester, finder);

    // 1. Encrypted file: the passphrase field appears, naming the file.
    await tester.tap(find.text('Choose .cake files'));
    await pumpUntil(find.text('Passphrase required'));
    expect(find.textContaining('guardian-1.cake is protected'), findsOneWidget);

    // A wrong passphrase keeps the dialog open with an inline error.
    await tester.enterText(
        find.byKey(const ValueKey('guardian_import_passphrase')), 'not-the-passphrase');
    await tester.tap(find.byKey(const ValueKey('guardian_import_unlock')));
    await pumpUntil(find.textContaining('Wrong passphrase'));

    await tester.enterText(
        find.byKey(const ValueKey('guardian_import_passphrase')), _filePassphrase);
    await tester.tap(find.byKey(const ValueKey('guardian_import_unlock')));
    await pumpUntil(find.text('Imported: 2 · Required: 3'));

    // 2. The raw file is imported without any prompt.
    expect(find.text('Passphrase required'), findsNothing);
    expect(find.text('Imported: 2 · Required: 3'), findsOneWidget);
    expect(find.text('Share 1'), findsOneWidget);
    expect(find.text('Share 3'), findsOneWidget);

    // 3. Encrypted QR with a different passphrase: the remembered one fails
    // silently and the field is shown again for this QR.
    await tester.tap(find.text('Scan guardian QR'));
    await pumpUntil(find.textContaining('This QR code is protected'));
    await tester.enterText(
        find.byKey(const ValueKey('guardian_import_passphrase')), _qrPassphrase);
    await tester.tap(find.byKey(const ValueKey('guardian_import_unlock')));
    await pumpUntil(find.text('Imported: 3 · Required: 3'));
    expect(find.text('Share 5'), findsOneWidget);

    await tester.ensureVisible(find.text('Continue to wallet restoration'));
    await tester.tap(find.text('Continue to wallet restoration'));
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    while (restored == null && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    final wallet = restored;
    expect(wallet, isNotNull);
    expect(wallet!.fromGuardians, isTrue);
    expect(wallet.address, address);
    expect(wallet.spendKey, '01${'00' * 31}');
    expect(wallet.height, 3141592);
    expect(wallet.guardianShares, hasLength(3));
    wallet.clearGuardianShares();
  }, variant: _formats);

  testWidgets('a damaged and a forged file do not stop the recovery', (tester) async {
    final format = _formats.currentValue!;
    late Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('guardian-forged-');
      final shares = await GuardianKeys.split(
          threshold: 3,
          count: 5,
          height: 7,
          moneroSpend: '01${'00' * 31}',
          moneroAddress: address,
          formatVersion: format);
      for (final share in shares) {
        final bytes = share.toBytes();
        final value = bytes.length - (format == 1 ? 64 : 129);
        final checksum = bytes.length - 32;
        // Share 2 comes from a guardian who changed it and repaired the checksum.
        if (share.shareIndex == 2) {
          bytes[value] ^= 1;
          // In format 1 it leaves out the two bytes with the length of the label.
          final checked = [...bytes.take(format == 1 ? 4 : 6), ...bytes.sublist(6, checksum)];
          bytes.setAll(checksum, sha256.convert(checked).bytes);
        }
        if (share.shareIndex == 3) bytes[value] ^= 1;
        await File('${dir.path}/guardian-${share.shareIndex}.cake').writeAsBytes(bytes);
        share.dispose();
      }
      // File 6 is share 5 of another backup of the same wallet, with the same numbers.
      final others = await GuardianKeys.split(
          threshold: 3,
          count: 5,
          height: 7,
          moneroSpend: '01${'00' * 31}',
          moneroAddress: address,
          formatVersion: format);
      await File('${dir.path}/guardian-6.cake').writeAsBytes(others.last.toBytes());
      for (final share in others) {
        share.dispose();
      }
    });
    addTearDown(() => dir.deleteSync(recursive: true));
    void offer(List<int> indexes) => FilePicker.platform = _FakeFilePicker([
          for (final i in indexes)
            PlatformFile(
                name: 'guardian-$i.cake',
                path: '${dir.path}/guardian-$i.cake',
                size: File('${dir.path}/guardian-$i.cake').lengthSync()),
        ]);

    RestoredWallet? restored;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: S.delegate.supportedLocales,
      locale: const Locale('en'),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            restored = await Navigator.of(context).push<RestoredWallet>(MaterialPageRoute(
                builder: (_) =>
                    GuardianRecoveryPage(GuardianBackupViewModel(), scanQr: (_) async => null)));
          },
          child: const Text('restore'),
        ),
      ),
    ));
    await tester.tap(find.text('restore'));
    await tester.pumpAndSettle();

    // Files that do not serve are named and the ones after them are still imported.
    offer([1, 6, 2, 3, 1, 4]);
    await tester.tap(find.text('Choose .cake files'));
    await _pumpUntil(tester, find.textContaining('guardian-3.cake: Corrupt share'));
    expect(find.textContaining('guardian-6.cake: This share belongs to another'), findsOneWidget);
    expect(find.textContaining('guardian-1.cake: Invalid or incompatible'), findsOneWidget);
    expect(find.text('Imported: 3 · Required: 3'), findsOneWidget);
    for (final (index, imported) in [(1, true), (2, true), (3, false), (4, true), (5, false)]) {
      expect(find.text('Share $index'), imported ? findsOneWidget : findsNothing);
    }

    // Two good shares are not enough. The imported ones stay for another attempt.
    final proceed = find.text('Continue to wallet restoration');
    await tester.ensureVisible(proceed);
    await tester.tap(proceed);
    await _pumpUntil(tester, find.textContaining('These shares do not rebuild the wallet'));
    expect(find.text('Imported: 3 · Required: 3'), findsOneWidget);
    expect(restored, isNull);

    offer([5]);
    await tester.tap(find.text('Choose .cake files'));
    await _pumpUntil(tester, find.text('Imported: 4 · Required: 3'));
    await tester.ensureVisible(proceed);
    await tester.tap(proceed);
    await _pumpUntil(tester, find.text('Some shares do not fit'));
    expect(find.textContaining('were left out: 2.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final wallet = restored!;
    expect((wallet.address, wallet.spendKey, wallet.height), (address, '01${'00' * 31}', 7));
    // The archive of the restored wallet must not hand out the forged share again.
    final kept = wallet.guardianShares!.map(CakeShare.fromBytes).toList();
    expect([for (final share in kept) share.shareIndex], [1, 4, 5]);
    for (final share in kept) {
      share.dispose();
    }
    wallet.clearGuardianShares();
  }, variant: _formats);
}
