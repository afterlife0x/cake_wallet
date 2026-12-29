import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:bip39/bip39.dart' as bip39;
import 'package:blockchain_utils/bip/monero/monero_base.dart';
import 'package:cake_recovery_engine/cake_recovery_engine.dart';
import 'package:crypto/crypto.dart';

typedef RecoveryKeys = ({String? address, String? spend, String? view, String? seed, int height});

/// The label that every share of a set repeats in clear text. [identity] tells
/// which wallet the set recovers.
typedef _Label = ({String version, String kind, String setId, int height, String identity});

/// Versioned application metadata; v1 .cake files remain engine-compatible.
/// The random identifier distinguishes separate backups of the same wallet.
class GuardianKeys {
  /// The format of new shares. Every app that takes one must be able to read it, also
  /// the Cupcake of each guardian: a version that only knows format 1 refuses format 2.
  static const shareFormat = 1;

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
    int formatVersion = shareFormat,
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
      final _Label label = (
        version: zcashSeed == null ? 'cake-ios-3' : 'cake-ios-2',
        kind: kind,
        setId: setId,
        height: height,
        identity: zcashSeed == null
            ? _moneroCommitment(moneroAddress!, setId)
            : _zcashCommitment(secret, kind, setId),
      );
      // The engine refuses a key that a recovery would not accept, and rebuilds
      // the key from the new shares before it wipes it.
      return await _engine(label).splitSecret(
        secret: secret,
        threshold: threshold,
        totalShares: count,
        userLabel: jsonEncode([label.version, kind, setId, height, label.identity]),
        expectedPublicKey: utf8.encode(label.identity),
        formatVersion: formatVersion,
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

  static CakeRecoveryEngine _engine(_Label label) =>
      CakeRecoveryEngine(derivePublicKey: (secret) => utf8.encode(_identityOf(secret, label)!));

  /// What a set with [label] must say about the right secret. Null for legacy Zcash
  /// sets, whose label does not identify the wallet.
  static String? _identityOf(Uint8List secret, _Label label) {
    if (label.kind == 'monero') {
      final address = Monero.fromPrivateSpendKey(secret).primaryAddress;
      return label.version == 'cake-ios-1' ? address : _moneroCommitment(address, label.setId);
    }
    return label.version == 'cake-ios-1'
        ? null
        : _zcashCommitment(secret, label.kind, label.setId);
  }

  static _Label _labelOf(List<CakeShare> shares) {
    if (shares.isEmpty) throw const InsufficientSharesException();
    if (shares.first.threshold < 3) throw const FormatException('Minimum threshold is three.');
    final text = shares.first.userLabel;
    if (utf8.encode(text).length > 1175) throw const FormatException();
    if (jsonDecode(text)
        case [
          final String version,
          final String kind,
          final String setId,
          final int height,
          final String identity
        ]
        when RegExp(r'^[0-9a-f]{32}$').hasMatch(setId) && height >= 0 && height <= 0xffffffff) {
      final supported = switch (version) {
        'cake-ios-1' => const ['monero', 'zcash-16', 'zcash-32'],
        'cake-ios-2' => const ['zcash-16', 'zcash-32'],
        'cake-ios-3' => const ['monero'],
        _ => const <String>[],
      };
      if (supported.contains(kind)) {
        return (version: version, kind: kind, setId: setId, height: height, identity: identity);
      }
    }
    throw const FormatException('Unsupported recovery set.');
  }

  /// Recovers from shares that must all be right, such as those of the local archive.
  /// Consumes them.
  static Future<RecoveryKeys> recover(List<CakeShare> shares,
      {bool includeMoneroKeys = true,
      bool includeZcashSeed = true,
      String? expectedZcashSeed}) async {
    Uint8List? secret;
    try {
      final label = _labelOf(shares);
      final legacyZcash = label.version == 'cake-ios-1' && label.kind != 'monero';
      if (legacyZcash && expectedZcashSeed == null) {
        throw const FormatException(
            'Legacy Zcash shares require the seed of a separately verified wallet for migration.');
      }
      secret = await const CakeRecoveryEngine().combineShares(shares);
      if (!legacyZcash && _identityOf(secret, label) != label.identity) {
        throw const FormatException('Recovered wallet identity mismatch.');
      }
      return _open(secret, label,
          includeMoneroKeys: includeMoneroKeys,
          includeZcashSeed: includeZcashSeed,
          expectedZcashSeed: expectedZcashSeed);
    } finally {
      zeroize(secret);
      for (final share in shares) {
        share.dispose();
      }
    }
  }

  /// Recovers although some of the serialized shares were changed, as long as enough
  /// good ones remain. The keys are always right. `rejected` holds the indexes of the
  /// shares that do not fit them. Borrows [files].
  ///
  /// Throws [IdentityMismatch] when no combination gives the wallet of the label. Runs
  /// in its own isolate because many wrong shares mean many combinations to try.
  static Future<({RecoveryKeys keys, List<int> rejected})> recoverTolerant(
          List<Uint8List> files) =>
      Isolate.run(() => _recoverTolerant(files));

  static Future<({RecoveryKeys keys, List<int> rejected})> _recoverTolerant(
      List<Uint8List> files) async {
    final shares = <CakeShare>[];
    Uint8List? secret;
    try {
      for (final file in files) {
        shares.add(CakeShare.fromBytes(file));
      }
      final label = _labelOf(shares);
      if (label.version == 'cake-ios-1' && label.kind != 'monero') {
        throw const FormatException(
            'Legacy Zcash shares require the seed of a separately verified wallet for migration.');
      }
      final result = await _engine(label).combineRobust(shares, utf8.encode(label.identity));
      secret = result.secret;
      return (
        keys: _open(secret, label),
        rejected: [for (final position in result.rejected) shares[position].shareIndex],
      );
    } finally {
      zeroize(secret);
      for (final share in shares) {
        share.dispose();
      }
      // This isolate received its own copy of the files.
      files.forEach(zeroize);
    }
  }

  /// Turns a [secret] whose identity was checked into the keys of its wallet.
  static RecoveryKeys _open(Uint8List secret, _Label label,
      {bool includeMoneroKeys = true, bool includeZcashSeed = true, String? expectedZcashSeed}) {
    if (label.kind == 'monero') {
      final wallet = Monero.fromPrivateSpendKey(secret);
      return (
        address: wallet.primaryAddress,
        spend: includeMoneroKeys ? _hex(secret) : null,
        view: includeMoneroKeys ? _hex(wallet.privateViewKey.raw) : null,
        seed: null,
        height: label.height,
      );
    }
    final entropy = Uint8List.sublistView(secret, 0, label.kind == 'zcash-16' ? 16 : 32);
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
      height: label.height,
    );
  }
}
