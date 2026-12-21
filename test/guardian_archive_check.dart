// Standalone check with synthetic shares; never uses a real wallet.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cw_core/encryption_file_utils.dart';

Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp('guardian-archive-check-');
  final original = Uint8List.fromList(List.generate(32, (i) => i + 1));
  final shares = await const CakeRecoveryEngine().splitSecret(
    secret: Uint8List.fromList(original),
    threshold: 3,
    totalShares: 5,
    userLabel: 'synthetic-archive-check',
  );
  final loaded = <CakeShare>[];
  final encryption = encryptionFileUtilsFor(false);
  final path = '${directory.path}/guardians.enc';
  const password = 'synthetic-test-wallet-password-not-a-real-wallet';
  try {
    final encoded = <String>[];
    for (final share in shares) {
      final bytes = share.toBytes();
      try {
        encoded.add(base64Encode(bytes));
      } finally {
        zeroize(bytes);
      }
    }
    final data = jsonEncode({
      'names': ['Alice', 'Bob', 'Carol', 'Dan', 'Eve'],
      'shares': encoded
    });
    await encryption.write(path: path, password: password, data: data);
    final disk = await File(path).readAsBytes();
    if (base64Encode(disk) == base64Encode(utf8.encode(data)) || disk.isEmpty) {
      throw StateError('Archive was not encrypted.');
    }
    final decoded = jsonDecode(await encryption.read(path: path, password: password)) as Map;
    if ((decoded['names'] as List).first != 'Alice') throw StateError('Name not preserved.');
    for (final entry in decoded['shares'] as List) {
      final bytes = base64Decode(entry as String);
      try {
        loaded.add(CakeShare.fromBytes(bytes));
      } finally {
        zeroize(bytes);
      }
    }
    for (var i = 0; i < loaded.length; i++) {
      final bytes = loaded[i].toBytes();
      try {
        if (base64Encode(bytes) != encoded[i]) throw StateError('Share changed on re-export.');
      } finally {
        zeroize(bytes);
      }
    }
    final recovered = await const CakeRecoveryEngine().combineShares(loaded.take(3).toList());
    try {
      if (base64Encode(recovered) != base64Encode(original)) throw StateError('Recovery failed.');
    } finally {
      zeroize(recovered);
    }
    var rejectedWrongPassword = false;
    try {
      await encryption.read(path: path, password: 'wrong-password');
    } catch (_) {
      rejectedWrongPassword = true;
    }
    if (!rejectedWrongPassword) throw StateError('Wrong password accepted.');
    print(
        'PASS: encrypted archive, names, identical re-export, threshold recovery, wrong-password rejection.');
  } finally {
    zeroize(original);
    for (final share in [...shares, ...loaded]) {
      share.dispose();
    }
    await directory.delete(recursive: true);
  }
}
