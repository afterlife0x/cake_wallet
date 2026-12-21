import 'dart:io';
import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_archive.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('guardian archive persists exact binary shares and rejects corrupt storage', () async {
    final directory = await Directory.systemTemp.createTemp('guardian-storage-test-');
    final file = File('${directory.path}/guardians.enc');
    final archive = GuardianArchive(file, password: 'synthetic password', directPassword: false);
    final shares = await const CakeRecoveryEngine().splitSecret(
        secret: Uint8List(32)..[0] = 1, threshold: 3, totalShares: 3, userLabel: 'fixture');
    final roster = GuardianRoster({'threshold': 3}, shares.map((s) => s.toBytes()).toList());
    try {
      expect(await archive.read(), isNull);
      await archive.write(roster);
      final loaded = (await archive.read())!;
      try {
        expect(loaded.metadata, roster.metadata);
        expect(loaded.shares, roster.shares);
      } finally {
        loaded.dispose();
      }
      final wrongPassword = GuardianArchive(file, password: 'wrong', directPassword: false);
      await expectLater(wrongPassword.read(), throwsA(isA<Exception>()));
      final encrypted = await file.readAsBytes();
      await file.writeAsBytes(encrypted.sublist(0, 20));
      await expectLater(archive.read(), throwsA(isA<Exception>()));
    } finally {
      for (final share in shares) {
        share.dispose();
      }
      roster.dispose();
      await directory.delete(recursive: true);
    }
  });
}
