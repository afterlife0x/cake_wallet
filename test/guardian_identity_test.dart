import 'dart:convert';
import 'dart:typed_data';
import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:cake_wallet/core/guardian_recovery/guardian_keys.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a dishonest guardian can do: change the value and repair the checksum.
Uint8List forged(CakeShare share) {
  final bytes = share.toBytes();
  bytes[bytes.length - 64] ^= 1;
  final checked = [...bytes.take(4), ...bytes.sublist(6, bytes.length - 32)];
  return bytes..setAll(bytes.length - 32, sha256.convert(checked).bytes);
}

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

  group('recovery with a forged share', () {
    final key = Uint8List(32)..[0] = 1;
    final address = Monero.fromPrivateSpendKey(key).primaryAddress;
    Future<List<CakeShare>> monero() => GuardianKeys.split(
        threshold: 3, count: 5, height: 42, moneroSpend: '01${'00' * 31}', moneroAddress: address);
    Future<List<CakeShare>> zcash() =>
        GuardianKeys.split(threshold: 3, count: 5, height: 42, zcashSeed: seed);

    for (final (name, split) in [('Monero', monero), ('Zcash', zcash)]) {
      test('$name: enough good shares recover and the forged one is named', () async {
        final shares = await split();
        for (final wrong in [0, 1, 3]) {
          final files = [
            for (final i in [3, 0, 1, 4]) i == wrong ? forged(shares[i]) : shares[i].toBytes()
          ];
          final before = files.map(base64Encode).toList();
          final (:keys, :rejected) = await GuardianKeys.recoverTolerant(files);
          expect(rejected, [wrong + 1]);
          expect(keys.height, 42);
          expect(name == 'Monero' ? keys.address : keys.seed, name == 'Monero' ? address : seed);
          expect(files.map(base64Encode), before, reason: 'the files are only borrowed');
        }
      });
      test('$name: too few good shares give an error and never another wallet', () async {
        final shares = await split();
        final files = [shares[0].toBytes(), forged(shares[1]), shares[2].toBytes()];
        await expectLater(GuardianKeys.recoverTolerant(files), throwsA(isA<IdentityMismatch>()));
        final (:keys, :rejected) =
            await GuardianKeys.recoverTolerant([...files, shares[4].toBytes()]);
        expect(rejected, [2]);
        expect(name == 'Monero' ? keys.spend : keys.seed, name == 'Monero' ? '01${'00' * 31}' : seed);
      });
    }
    test('all good shares: nothing is rejected', () async {
      final files = [for (final share in await monero()) share.toBytes()];
      expect((await GuardianKeys.recoverTolerant(files)).rejected, isEmpty);
    });
    test('the local archive accepts no forged share', () async {
      final shares = await monero();
      final files = [for (var i = 0; i < 4; i++) i == 2 ? forged(shares[i]) : shares[i].toBytes()];
      await expectLater(GuardianKeys.recover(files.map(CakeShare.fromBytes).toList()),
          throwsA(isA<CorruptShareException>()));
    });
    test('legacy sets: Monero recovers, Zcash still needs a separate identity', () async {
      final old = await legacy('monero', address, Uint8List.fromList(key));
      final (:keys, :rejected) =
          await GuardianKeys.recoverTolerant([for (final share in old) share.toBytes()]);
      expect((keys.address, rejected.length), (address, 0));
      final zcash = await legacy(
          'zcash-16', '', Uint8List.fromList([...List.filled(16, 0xab), ...List.filled(16, 0)]));
      await expectLater(
          GuardianKeys.recoverTolerant([for (final share in zcash) share.toBytes()]),
          throwsFormatException);
    });
    test('unsupported labels and too few shares are refused', () async {
      for (final label in [
        'text',
        '{}',
        '["cake-ios-3","monero","${'0' * 32}",42]',
        '["cake-ios-2","monero","${'0' * 32}",42,"$address"]',
        '["cake-ios-3","zcash-16","${'0' * 32}",42,"${'0' * 64}"]',
        '["cake-ios-4","monero","${'0' * 32}",42,"${'0' * 64}"]',
        '["cake-ios-3","monero","${'0' * 31}",42,"${'0' * 64}"]',
        '["cake-ios-3","monero","${'0' * 32}",-1,"${'0' * 64}"]',
        '["cake-ios-3","monero","${'0' * 32}",4294967296,"${'0' * 64}"]',
        '["cake-ios-3","monero","${'0' * 32}","42","${'0' * 64}"]',
      ]) {
        final shares = await const CakeRecoveryEngine().splitSecret(
            secret: Uint8List.fromList(key), threshold: 3, totalShares: 3, userLabel: label);
        final files = [for (final share in shares) share.toBytes()];
        await expectLater(GuardianKeys.recoverTolerant(files), throwsFormatException);
        await expectLater(GuardianKeys.recover(shares), throwsFormatException);
      }
      final shares = await monero();
      await expectLater(
          GuardianKeys.recoverTolerant([for (final share in shares.take(2)) share.toBytes()]),
          throwsA(isA<InsufficientSharesException>()));
      await expectLater(GuardianKeys.recoverTolerant([]),
          throwsA(isA<InsufficientSharesException>()));
    });
  });
}
