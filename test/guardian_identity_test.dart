import 'dart:convert';
import 'dart:typed_data';
import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final seed = bip39.entropyToMnemonic('ab' * 16);
  final otherSeed = bip39.entropyToMnemonic('cd' * 16);
  Future<List<CakeShare>> legacy(String kind, String identity, Uint8List secret) =>
      const CakeRecoveryEngine().splitSecret(
          secret: secret,
          threshold: 3,
          totalShares: 3,
          userLabel: jsonEncode(['cake-ios-1', kind, '01' * 16, 42, identity]));

  test('new Monero shares hide address and recover the original wallet', () async {
    final secret = Uint8List(32)..[0] = 1;
    final address = Monero.fromPrivateSpendKey(secret).primaryAddress;
    final shares = await GuardianKeys.split(
        threshold: 3, count: 3, height: 42, moneroSpend: '01${'00' * 31}', moneroAddress: address);
    expect(shares.first.userLabel.contains(address), isFalse);
    expect(jsonDecode(shares.first.userLabel)[0], 'cake-ios-3');
    expect((await GuardianKeys.recover(shares)).address, address);
  });
  test('legacy Monero sets remain recoverable', () async {
    final secret = Uint8List(32)..[0] = 1;
    final address = Monero.fromPrivateSpendKey(secret).primaryAddress;
    final shares = await legacy('monero', address, secret);
    expect((await GuardianKeys.recover(shares)).address, address);
  });
  test('legacy Zcash requires independent identity and rejects another wallet', () async {
    Future<List<CakeShare>> shares() => legacy(
        'zcash-16', '', Uint8List.fromList([...List.filled(16, 0xab), ...List.filled(16, 0)]));
    await expectLater(GuardianKeys.recover(await shares()), throwsFormatException);
    await expectLater(
        GuardianKeys.recover(await shares(), expectedZcashSeed: otherSeed), throwsFormatException);
    final recovered = await GuardianKeys.recover(await shares(), expectedZcashSeed: seed);
    expect(recovered.seed, seed);
  });
  test('archive validation does not return a new seed string', () async {
    final shares = await GuardianKeys.split(threshold: 3, count: 3, height: 42, zcashSeed: seed);
    final recovered =
        await GuardianKeys.recover(shares, expectedZcashSeed: seed, includeZcashSeed: false);
    expect(recovered.seed, isNull);
    expect(recovered.height, 42);
  });
  test('modern Zcash still rejects identity substitution', () async {
    final shares = await GuardianKeys.split(threshold: 3, count: 3, height: 42, zcashSeed: seed);
    await expectLater(
        GuardianKeys.recover(shares, expectedZcashSeed: otherSeed), throwsFormatException);
  });
}
