// Run with the TransferCheck executable as the sole argument. All inputs are synthetic.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';

Future<void> main(List<String> args) async {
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
      final process = await Process.start(args.single, []);
      final output =
          process.stdout.transform(utf8.decoder).transform(const LineSplitter()).toList();
      for (final index in [4, 0, 2]) {
        final bytes = shares[index].toBytes();
        try {
          process.stdin.writeln(base64Encode(bytes));
        } finally {
          zeroize(bytes);
        }
      }
      await process.stdin.close();
      final returned = await output;
      if (await process.exitCode != 0 || returned.length != 3) {
        throw StateError('Guardian transport failed');
      }
      final imported = <CakeShare>[];
      for (final line in returned) {
        final bytes = base64Decode(line);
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
  print('3-of-5 custody and recovery passed for Monero and 12/24-word Zcash, in both formats.');
}
