import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:threshold_recovery/src/gf256.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

/// Shares made by other implementations, never by this SDK.
Future<void> interopContract() async {
  _slip39();
  await _privy();
  print('PASS vectors from Trezor and Privy');
}

Uint8List _hex(String text) => Uint8List.fromList([
      for (var i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ]);

/// Recombines points as SLIP-39 does: the secret is at x = 255, and x = 254
/// holds four bytes of its HMAC followed by the key of that HMAC.
String _slip39Secret(Map<int, String> points) {
  final size = points.values.first.length ~/ 2;
  final line = Interpolation(Uint8List.fromList(points.keys.toList()));
  final values =
      Uint8List.fromList([for (final y in points.values) ..._hex(y)]);
  final secret = Uint8List(size);
  final proof = Uint8List(size);
  line.evaluate(values, secret, at: 255);
  line.evaluate(values, proof, at: 254);
  final mac = Hmac(sha256, proof.sublist(4)).convert(secret).bytes;
  check(same(proof.sublist(0, 4), mac.sublist(0, 4)), 'SLIP-39 digest');
  return secret.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Official vectors 41 and 36 of github.com/trezor/python-shamir-mnemonic, with
/// the words decoded to points. The digests prove the interpolation.
void _slip39() {
  _slip39Secret({
    7: '3ed2fa64acf769131509ca05437606b1',
    9: '58ccc8f63e2232eb372d91241e61506b',
    0: '0d5f0655e0645fad705c1e128887678f',
  });
  // A two-of-n sharing whose points are themselves shared, by three and by two.
  _slip39Secret({
    2: _slip39Secret({
      0: '82a363ed145a49a4e37311253c105846c0afb13b74e5ddda9cc25d7aae49bc89',
      1: 'd127f1f9bc12e3856fb3983104783b71480d249d80101568def4a41100177dfb',
      4: '4bde8a604105f3a6c32f2f547131aafea756725a28e80a14d59d8f05c4adcca5',
    }),
    3: _slip39Secret({
      1: '094ed0a7c9b50a3dcecc037bb4e34eb5b158a8ee3f8ea661e76521e07629e663',
      2: '98091ab3396a2e9ab9d6889b6507fce1e3c12dd0a2676ee52bb1b389ec320a90',
    }),
  });
}

/// Made by github.com/privy-io/shamir-secret-sharing from the secret 0..31.
Future<void> _privy() async {
  for (final (t, points) in [
    (
      2,
      {
        82: 'f96f549355ad7770f3d1902fa44f8f5ed56fc89cea2e8d7ca49c350a08c8f3e5',
        222: 'd149c6065c8c8e98d48336c185bbe857573195d6591fa1cee3e562f86e32bd48',
        160: '29c4fa8d9eb66a1f0dc018a5bfd6ed955caff7345f12129c88a23e763f2a140c',
      }
    ),
    (
      3,
      {
        83: 'eb8d092f8e1b6a60cc926a7bc2872ad83e05f852d3333fafd91140cce1719439',
        246: 'b90528020fb54d1c7f7985ed92d137956b445fddfc507c979fb84baa72b185b7',
        243: '9f6fbd9880ef7118106163b44fbf23276f6bac2a133472c0f7ff73cb635d9d2a',
        132: '24f683806ad512cbc802931d113702002ec3f62040468446777661913a0cdc74',
        163: '1a31a8418d979b646f4e48005e378c2debfb5b2d3d859e87d62ada54b01c5af5',
      }
    ),
  ]) {
    for (var skip = 0; skip <= points.length - t; skip++) {
      final secret = await ThresholdRecovery.recover(
          files: [
            for (final e in points.entries.skip(skip))
              shareFile([1, e.key, t, 255], [], _hex(e.value)),
          ],
          expectedPublicKey: demo.demoIdentity(sampleSecret()),
          derivePublicKey: demo.demoIdentity);
      check(same(secret, sampleSecret()), 'Privy $t of ${points.length}');
    }
  }
}
