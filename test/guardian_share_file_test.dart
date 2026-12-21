import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_share_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encrypted guardian share round-trips and rejects tampering', () async {
    final shares = await const CakeRecoveryEngine().splitSecret(
      secret: Uint8List(32)..fillRange(0, 32, 7),
      threshold: 3,
      totalShares: 3,
      userLabel: 'encrypted-share-test',
    );
    const passphrase = 'guardian-passphrase-2026';
    Uint8List? encrypted;
    Uint8List? plaintext;
    CakeShare? loaded;
    try {
      final encryptedBytes = await GuardianShareFile.encrypt(shares.first, passphrase);
      encrypted = encryptedBytes;
      expect(encryptedBytes.first, GuardianShareFile.encryptedVersion);
      await expectLater(
        GuardianShareFile.encrypt(shares.first, 'short'),
        throwsA(isA<ArgumentError>()),
      );

      final plaintextBytes = await GuardianShareFile.decrypt(encryptedBytes, passphrase);
      plaintext = plaintextBytes;
      loaded = CakeShare.fromBytes(plaintextBytes);
      expect(loaded.shareIndex, shares.first.shareIndex);
      expect(loaded.userLabel, shares.first.userLabel);

      await expectLater(
        GuardianShareFile.decrypt(encryptedBytes, 'wrong-passphrase'),
        throwsA(anything),
      );

      final tampered = Uint8List.fromList(encryptedBytes)
        ..[encryptedBytes.length - 1] ^= 1;
      try {
        await expectLater(
          GuardianShareFile.decrypt(tampered, passphrase),
          throwsA(anything),
        );
      } finally {
        zeroize(tampered);
      }
    } finally {
      zeroize(encrypted);
      zeroize(plaintext);
      loaded?.dispose();
      for (final share in shares) {
        share.dispose();
      }
    }
  });
}
