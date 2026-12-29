import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as reference;
import 'package:threshold_recovery/src/choices.dart';
import 'package:threshold_recovery/src/gf256.dart';
import 'package:threshold_recovery/src/hedged_random.dart';
import 'package:threshold_recovery/src/oaep.dart';
import 'package:threshold_recovery/src/sha256.dart';

import 'support.dart';

/// Plays back fixed values and insists on being asked for whole bytes.
final class _Scripted implements Random {
  _Scripted(this.next);
  final int Function() next;

  @override
  int nextInt(int max) {
    check(max == 256, 'uniform bytes');
    return next();
  }

  @override
  bool nextBool() => throw UnsupportedError('Not used');

  @override
  double nextDouble() => throw UnsupportedError('Not used');
}

Future<void> coreContract() async {
  _field();
  _perfectSecrecy();
  _hashes();
  await _hedging();
  _allOrNothing();
  _choices();
  print('PASS exhaustive field, secrecy, hash and randomness checks');
}

void _field() {
  for (var a = 0; a < 256; a++) {
    for (var b = 0; b < 256; b++) {
      check(multiply(a, b) == product(a, b), '$a * $b');
    }
    if (a != 0) check(product(a, inverse(a)) == 1, '1 / $a');
  }
}

/// For threshold two, every share value is equally likely for every secret
/// byte, at every index. One share therefore says nothing about the secret.
void _perfectSecrecy() {
  final secret = Uint8List(256)..setAll(0, List.generate(256, (i) => i));
  for (final n in [2, 255]) {
    final seen = [for (var i = 0; i < n * 256; i++) Uint32List(8)];
    final points = Uint8List(n * 256);
    for (var coefficient = 0; coefficient < 256; coefficient++) {
      sharePoints(secret, 2, n, () => coefficient, points);
      for (var i = 0; i < points.length; i++) {
        seen[i][points[i] >> 5] |= 1 << (points[i] & 31);
      }
    }
    check(seen.every((bits) => bits.every((word) => word == 0xffffffff)),
        'one of two shares is uniform');
  }
  // The self-check made before the secret is wiped notices any wrong byte.
  final random = Random(1);
  for (final (t, n) in [(2, 2), (2, 3), (3, 5), (5, 5)]) {
    final points = Uint8List(n * 256);
    sharePoints(secret, t, n, () => random.nextInt(256), points);
    check(pointsEncode(secret, t, n, points), 'good points');
    for (var i = 0; i < points.length; i += 37) {
      points[i] ^= 1;
      check(!pointsEncode(secret, t, n, points), 'damaged point $i of $t/$n');
      points[i] ^= 1;
    }
    check(!pointsEncode(Uint8List(256), t, n, points), 'another secret');
  }
}

void _hashes() {
  Uint8List digest(List<List<int>> parts) {
    final out = Uint8List(32);
    sha256([for (final part in parts) Uint8List.fromList(part)], out);
    return out;
  }

  String hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  // FIPS 180-4 and RFC 4231 examples.
  for (final (text, expected) in [
    ('', 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
    ('abc', 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'),
    (
      'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1'
    ),
  ]) {
    check(hex(digest([ascii.encode(text)])) == expected, 'SHA-256 of "$text"');
  }
  final mac = Uint8List(32);
  hmacSha256(ascii.encode('Jefe'),
      [ascii.encode('what do ya want '), ascii.encode('for nothing?')], mac);
  check(
      hex(mac) ==
          '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      'HMAC-SHA-256');

  var refused = false;
  try {
    hmacSha256(Uint8List(65), [], mac);
  } on ArgumentError {
    refused = true;
  }
  check(refused, 'HMAC key limit');

  final random = Random(2);
  List<int> bytes(int n) => List.generate(n, (_) => random.nextInt(256));
  for (var length = 0; length < 260; length++) {
    final data = bytes(length);
    final cut = random.nextInt(length + 1);
    final parts = [data.sublist(0, cut), data.sublist(cut)];
    check(same(digest(parts), reference.sha256.convert(data).bytes),
        'SHA-256 of $length bytes');
    final key = bytes(length % 65);
    hmacSha256(Uint8List.fromList(key),
        [for (final part in parts) Uint8List.fromList(part)], mac);
    check(same(mac, reference.Hmac(reference.sha256, key).convert(data).bytes),
        'HMAC-SHA-256 of $length bytes');
  }
}

/// Made by OpenSSL 4.1.1 with a 98-byte RSA key, the label "label under test" and
/// the message 0, 1, ... 31, then decrypted without removing the padding.
const _openssl =
    '17cf1dc70caac38ec1580832bbbb9fe6fa86b5f175fcffd6a15654872663b8ab'
    'aafcf33bebeb4094232d44bd7aa22741df026923bd3d22c5f08e2b3080d77898'
    '8cd6fcae2b70f004a6aee53e2b89369ea369b837a3ad0b1d351fc6d22e7ed66858';

void _allOrNothing() {
  final label = ascii.encode('label under test');
  final encoded = Uint8List.fromList([
    for (var i = 0; i < _openssl.length; i += 2)
      int.parse(_openssl.substring(i, i + 2), radix: 16),
  ]);
  final message = Uint8List(32);
  check(oaepDecode(encoded, label, message) && same(message, sampleSecret()),
      'OpenSSL encoding');
  // Any changed bit, and any other label, is noticed and writes no output.
  final untouched = Uint8List(32);
  for (var bit = 0; bit < oaepBytes * 8; bit++) {
    encoded[bit >> 3] ^= 1 << (bit & 7);
    check(!oaepDecode(encoded, label, untouched), 'changed bit $bit');
    encoded[bit >> 3] ^= 1 << (bit & 7);
  }
  check(!oaepDecode(encoded, Uint8List(0), untouched), 'another label');
  // Every single byte of the digest and the marker counts.
  for (var i = 0; i < 33; i++) {
    final seed = List.filled(32, i);
    check(
        !oaepDecode(Uint8List.fromList(oaep(message, label, seed, wrong: i)),
            label, untouched),
        'wrong byte $i');
  }
  check(wiped([untouched]), 'no output on failure');
  // Encoding agrees with the second implementation in support.dart.
  final random = Random(3);
  for (var length = 0; length < 80; length++) {
    Uint8List bytes(int n) =>
        Uint8List.fromList(List.generate(n, (_) => random.nextInt(256)));
    final (text, name, seed) = (bytes(32), bytes(length), bytes(32));
    final output = Uint8List(oaepBytes);
    oaepEncode(text, name, seed, output);
    check(same(output, oaep(text, name, seed)), 'encoding');
    check(oaepDecode(output, name, message) && same(message, text), 'decoding');
  }
}

void _choices() {
  for (var n = 2; n <= 9; n++) {
    for (var k = 2; k <= n; k++) {
      var ways = 1;
      for (var i = 0; i < k; i++) {
        ways = ways * (n - i) ~/ (i + 1);
      }
      check(combinations(n, k) == ways, '$k of $n');
      for (final limit in [ways, ways + 1]) {
        final all = {for (final pick in choices(n, k, limit)) pick.join(',')};
        check(all.length == ways, 'every choice of $k of $n');
      }
      final some = choices(n, k, ways - 1).toList();
      check(some.length == ways - 1, 'limited choices of $k of $n');
      for (final pick in some) {
        check(pick.toSet().length == k && pick.every((i) => 0 <= i && i < n),
            'valid choice of $k of $n');
      }
    }
  }
  check(combinations(255, 254) == 255, 'exact for high thresholds');
}

Future<void> _hedging() async {
  final secret = sampleSecret();
  final context = ascii.encode('context');
  List<int> draw(Uint8List secret, Uint8List context, int Function() system) {
    final random = HedgedRandom(secret, context, _Scripted(system));
    final bytes = List.generate(100, (_) => random.nextByte());
    random.dispose();
    return bytes;
  }

  // The documented construction, computed with package:crypto.
  List<int> mac(List<int> key, List<int> data) =>
      reference.Hmac(reference.sha256, key).convert(data).bytes;
  var turn = 0;
  final got = draw(secret, context, () => turn++ * 7 & 255);
  final key = mac(secret, [
    ...ascii.encode('threshold_recovery/hedge/1\n'),
    ...context,
    for (var i = 0; i < 32; i++) i * 7 & 255,
  ]);
  final stream = [
    for (var block = 0; block < 4; block++)
      ...mac(key, [0, 0, 0, block]).reversed,
  ];
  check(
      same(got, [
        for (var i = 0; i < 100; i++) ((32 + i) * 7 & 255) ^ stream[i],
      ]),
      'system bytes XOR a stream keyed by the secret');

  // A generator stuck at zero still gives unrelated values for each secret
  // and each kind of backup.
  final stuck = draw(secret, context, () => 0);
  check(stuck.toSet().length > 50, 'stuck generator');
  check(!same(stuck, draw(Uint8List(32)..[0] = 1, context, () => 0)),
      'depends on the secret');
  check(!same(stuck, draw(secret, ascii.encode('other'), () => 0)),
      'depends on the parameters');
  // Without any system source there must be no shares at all.
  await rejects<UnsupportedError>(
      'missing generator',
      () async =>
          draw(secret, context, () => throw UnsupportedError('No source')));
}
