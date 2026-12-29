// Standalone adapter round trip with synthetic keys. Run from the configured app.
import 'dart:typed_data';
import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';

Future<void> main() async {
  final scalar = Uint8List(32)..[0] = 1;
  final address = Monero.fromPrivateSpendKey(scalar).primaryAddress;
  final spend = '01${'00' * 31}';
  for (final (seed, format) in [
    for (final format in [1, 2]) ...[
      (null, format),
      (bip39.entropyToMnemonic('ab' * 16), format),
      (bip39.entropyToMnemonic('cd' * 32), format),
    ],
  ]) {
    final shares = await GuardianKeys.split(
      threshold: 3,
      count: 5,
      height: 123,
      zcashSeed: seed,
      moneroSpend: seed == null ? spend : null,
      moneroAddress: seed == null ? address : null,
      formatVersion: format,
    );
    try {
      final imported = <CakeShare>[];
      for (final i in [4, 0, 2]) {
        final bytes = shares[i].toBytes();
        try {
          imported.add(CakeShare.fromBytes(bytes));
        } finally {
          zeroize(bytes);
        }
      }
      final result = await GuardianKeys.recover(imported);
      if (result.height != 123 ||
          result.seed != seed ||
          (seed == null && (result.spend != spend || result.address != address)))
        throw StateError('Round trip failed');
      try {
        await GuardianKeys.recover(shares.take(2).toList());
        throw StateError('Accepted insufficient shares');
      } on InsufficientSharesException {
        /* expected */
      }
    } finally {
      for (final s in shares) {
        s.dispose();
      }
    }
  }
}
