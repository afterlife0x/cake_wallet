// Standalone defensive regression checks using only synthetic wallets.
import 'dart:convert';
import 'dart:typed_data';

import 'package:bip39/bip39.dart' as bip39;
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_roster.dart';

Future<void> main() async {
  for (final format in [1, 2]) {
    await _check(format);
  }
  print(
      'PASS: binary archive, legacy decoding, truncation, subset recovery, extra-share consistency, Zcash commitment, in both formats.');
}

Future<void> _check(int format) async {
  final seed = bip39.entropyToMnemonic('ab' * 16);
  final original = await GuardianKeys.split(
      threshold: 3, count: 5, height: 42, zcashSeed: seed, formatVersion: format);
  final bytes = original.map((s) => s.toBytes()).toList();
  final roster = GuardianRoster({
    'threshold': 3,
    'names': ['A', 'B', 'C', 'D', 'E']
  }, bytes);
  final packed = roster.encode();
  final decoded = GuardianRoster.decode(packed);
  final alternate = await const CakeRecoveryEngine().splitSecret(
      secret: Uint8List(32)..fillRange(0, 32, 9),
      threshold: 3,
      totalShares: 5,
      userLabel: original.first.userLabel,
      formatVersion: format);
  try {
    if ((decoded.metadata['names'] as List).first != 'A') throw StateError('Names changed.');
    for (var i = 0; i < bytes.length; i++) {
      if (base64Encode(decoded.shares[i]) != base64Encode(bytes[i])) {
        throw StateError('Share changed.');
      }
    }

    for (final length in [0, 8, packed.length - 1]) {
      try {
        GuardianRoster.decode(Uint8List.sublistView(packed, 0, length)).dispose();
        throw StateError('Accepted an incomplete archive.');
      } on FormatException {
        // Expected.
      }
    }

    final recovered = await GuardianKeys.recover([
      for (final index in [4, 1, 3, 0]) CakeShare.fromBytes(decoded.shares[index])
    ]);
    if (recovered.seed != seed || recovered.height != 42) throw StateError('Recovery failed.');

    try {
      await GuardianKeys.recover([
        ...decoded.shares.take(3).map(CakeShare.fromBytes),
        alternate[3],
      ]);
      throw StateError('Accepted a share outside the recovered polynomial.');
    } on CorruptShareException {
      // Expected, even though the additional share is individually well formed.
      if (format != 1) rethrow;
    } on IncompatibleSharesException {
      // Format 2 names the other backup, although both have the same label.
      if (format != 2) rethrow;
    }

    try {
      await GuardianKeys.recover(alternate.take(3).toList());
      throw StateError('Accepted a wallet with a mismatched commitment.');
    } on FormatException {
      // Expected.
    }

    final old = GuardianRoster.decode(utf8.encode(jsonEncode({
      ...roster.metadata,
      'shares': bytes.map(base64Encode).toList(),
    })));
    try {
      if (base64Encode(old.shares[2]) != base64Encode(bytes[2])) {
        throw StateError('Legacy archive migration changed a share.');
      }
    } finally {
      old.dispose();
    }
  } finally {
    zeroize(packed);
    roster.dispose();
    decoded.dispose();
    for (final share in [...original, ...alternate]) {
      share.dispose();
    }
  }
}
