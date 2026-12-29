// Synthetic keys only. Set GUARDIAN_QR_READER to an executable that prints the
// text of the single QR code in the PNG passed as its argument (for example a
// CIDetector or ZXing wrapper) to also decode the image independently.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_file.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_qr.dart';
import 'package:flutter_test/flutter_test.dart';

final _formats = ValueVariant<int>({1, 2});

void main() {
  testWidgets('encrypted guardian QR decodes and restores with file shares', (tester) async {
    final format = _formats.currentValue!;
    await tester.runAsync(() async {
      final address = Monero.fromPrivateSpendKey(Uint8List(32)..[0] = 1).primaryAddress;
      final shares = await GuardianKeys.split(
          threshold: 3,
          count: 5,
          height: 99,
          moneroSpend: '01${'00' * 31}',
          moneroAddress: address,
          formatVersion: format);
      final encryptedFile =
          await GuardianShareFile.export(shares[1], passphrase: 'file-passphrase-2026');
      final rawFile = await GuardianShareFile.export(shares[2]);
      final qrPayload =
          await GuardianShareFile.export(shares[3], passphrase: 'qr-passphrase-2026!');
      for (final share in shares) {
        share.dispose();
      }
      final png = await GuardianShareQr.png(qrPayload);
      expect(png.sublist(0, 8), [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

      var scanned = base64Url.encode(qrPayload);
      final reader = Platform.environment['GUARDIAN_QR_READER'];
      if (reader != null) {
        final dir = await Directory.systemTemp.createTemp('guardian-qr-');
        try {
          final file = File('${dir.path}/guardian-4.png')..writeAsBytesSync(png);
          final result = await Process.run(reader, [file.path]);
          expect(result.exitCode, 0, reason: 'the QR reader could not decode the PNG');
          expect(result.stdout, scanned);
          scanned = result.stdout as String;
        } finally {
          dir.deleteSync(recursive: true);
        }
      }

      final envelope = base64Url.decode(scanned);
      expect(GuardianShareFile.isEncrypted(envelope), isTrue);
      await expectLater(GuardianShareFile.decrypt(envelope, 'file-passphrase-2026'),
          throwsA(isA<GuardianSharePassphraseException>()));
      final keys = await GuardianKeys.recover([
        CakeShare.fromBytes(await GuardianShareFile.decrypt(encryptedFile, 'file-passphrase-2026')),
        CakeShare.fromBytes(rawFile),
        CakeShare.fromBytes(await GuardianShareFile.decrypt(envelope, 'qr-passphrase-2026!')),
      ]);
      expect(keys.address, address);
      expect(keys.spend, '01${'00' * 31}');
      expect(keys.height, 99);
    });
  }, variant: _formats);
}
