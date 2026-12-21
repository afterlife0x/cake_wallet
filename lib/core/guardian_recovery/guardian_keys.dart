import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:crypto/crypto.dart';

typedef RecoveryKeys = ({String? address, String? spend, String? view, String? seed, int height});

/// Versioned application metadata; v1 .cake files remain engine-compatible.
/// The random identifier distinguishes separate backups of the same wallet.
class GuardianKeys {
  static final _random = Random.secure();
  static String _hex(List<int> bytes) =>
      bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _bytes(String hex) {
    if (!RegExp(r'^(?:[0-9a-fA-F]{2})+$').hasMatch(hex))
      throw const FormatException('Invalid wallet key.');
    return Uint8List.fromList(
      List.generate(hex.length ~/ 2, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16)),
    );
  }

  static Future<List<CakeShare>> split({
    required int threshold,
    required int count,
    required int height,
    String? moneroSpend,
    String? moneroAddress,
    String? zcashSeed,
  }) async {
    if (threshold < 3 || threshold > count || count > 255)
      throw const FormatException('Choose 3 to 255 guardians.');
    final secret = Uint8List(32);
    Uint8List? source;
    try {
      String kind;
      if (zcashSeed != null) {
        if (!bip39.validateMnemonic(zcashSeed))
          throw const FormatException('Unsupported wallet seed.');
        source = _bytes(bip39.mnemonicToEntropy(zcashSeed));
        if (source.length != 16 && source.length != 32)
          throw const FormatException('Use a 12- or 24-word wallet.');
        kind = 'zcash-${source.length}';
        for (var i = source.length; i < 32; i++) {
          secret[i] = _random.nextInt(256);
        }
      } else {
        kind = 'monero';
        source = _bytes(moneroSpend ?? '');
        if (source.length != 32 ||
            source.every((b) => b == 0) ||
            Monero.fromPrivateSpendKey(source).primaryAddress != moneroAddress) {
          throw const FormatException(
            'This wallet cannot be restored from a deterministic Monero spend key.',
          );
        }
      }
      secret.setAll(0, source);
      final setId = _hex(List.generate(16, (_) => _random.nextInt(256)));
      final label = jsonEncode([
        zcashSeed == null ? 'cake-ios-3' : 'cake-ios-2',
        kind,
        setId,
        height,
        zcashSeed == null
            ? _moneroCommitment(moneroAddress!, setId)
            : _zcashCommitment(secret, kind, setId),
      ]);
      return await const CakeRecoveryEngine().splitSecret(
        secret: secret,
        threshold: threshold,
        totalShares: count,
        userLabel: label,
      );
    } finally {
      zeroize(source);
      zeroize(secret);
    }
  }

  static String _zcashCommitment(Uint8List secret, String kind, String setId) {
    final domain = utf8.encode('Cake Guardians commitment v2/$kind/$setId/');
    final input = Uint8List(domain.length + secret.length)
      ..setAll(0, domain)
      ..setAll(domain.length, secret);
    try {
      return sha256.convert(input).toString();
    } finally {
      zeroize(input);
    }
  }

  static String _moneroCommitment(String address, String setId) =>
      sha256.convert(utf8.encode('Cake Guardians Monero identity v3/$setId/$address')).toString();

  static Future<RecoveryKeys> recover(List<CakeShare> shares,
      {bool includeMoneroKeys = true,
      bool includeZcashSeed = true,
      String? expectedZcashSeed}) async {
    Uint8List? secret;
    try {
      if (shares.isEmpty) throw InsufficientSharesException();
      if (shares.first.threshold < 3) throw const FormatException('Minimum threshold is three.');
      final label = shares.first.userLabel;
      if (utf8.encode(label).length > 1175) throw const FormatException();
      final m = jsonDecode(label);
      if (m is! List ||
          m.length != 5 ||
          (m[0] != 'cake-ios-1' && m[0] != 'cake-ios-2' && m[0] != 'cake-ios-3') ||
          m[2] is! String ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(m[2] as String) ||
          m[3] is! int ||
          (m[3] as int) < 0 ||
          (m[3] as int) > 0xffffffff) throw const FormatException('Unsupported recovery set.');
      secret = await const CakeRecoveryEngine().combineShares(shares);
      if (m[1] == 'monero') {
        final wallet = Monero.fromPrivateSpendKey(secret);
        final matches = m[0] == 'cake-ios-1'
            ? wallet.primaryAddress == m[4]
            : m[0] == 'cake-ios-3' &&
                _moneroCommitment(wallet.primaryAddress, m[2] as String) == m[4];
        if (secret.every((b) => b == 0) || !matches)
          throw const FormatException('Recovered address mismatch.');
        return (
          address: wallet.primaryAddress,
          spend: includeMoneroKeys ? _hex(secret) : null,
          view: includeMoneroKeys ? _hex(wallet.privateViewKey.raw) : null,
          seed: null,
          height: m[3] as int,
        );
      }
      if (m[1] != 'zcash-16' && m[1] != 'zcash-32')
        throw const FormatException('Unsupported wallet type.');
      if (m[0] != 'cake-ios-1' && m[0] != 'cake-ios-2') {
        throw const FormatException('Unsupported Zcash recovery set.');
      }
      if (m[0] == 'cake-ios-1' && expectedZcashSeed == null) {
        throw const FormatException(
            'Legacy Zcash shares require the seed of a separately verified wallet for migration.');
      }
      if (m[0] == 'cake-ios-2' &&
          _zcashCommitment(secret, m[1] as String, m[2] as String) != m[4]) {
        throw const FormatException('Recovered Zcash commitment mismatch.');
      }
      final entropy = Uint8List.sublistView(secret, 0, m[1] == 'zcash-16' ? 16 : 32);
      if (expectedZcashSeed != null) {
        if (!bip39.validateMnemonic(expectedZcashSeed)) throw const FormatException();
        final expected = _bytes(bip39.mnemonicToEntropy(expectedZcashSeed));
        try {
          var difference = expected.length ^ entropy.length;
          for (var i = 0; i < entropy.length && i < expected.length; i++) {
            difference |= entropy[i] ^ expected[i];
          }
          if (difference != 0) throw const FormatException('Recovered wallet identity mismatch.');
        } finally {
          zeroize(expected);
        }
      }
      return (
        address: null,
        spend: null,
        view: null,
        seed: includeZcashSeed ? bip39.entropyToMnemonic(_hex(entropy)) : null,
        height: m[3] as int,
      );
    } finally {
      zeroize(secret);
      for (final share in shares) {
        share.dispose();
      }
    }
  }
}
