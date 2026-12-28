import "dart:convert";
import "dart:math" show Random;
import "dart:typed_data";

import "memory.dart";
import "sha256.dart";

/// System randomness combined with bytes only the holder of the secret can
/// compute: system XOR HMAC(HMAC(secret, context and salt), counter).
///
/// With a sound generator the XOR is still uniform and independent of the
/// secret, so sharing keeps its perfect secrecy. If the generator is
/// predictable, an attacker also has to guess the secret. Splitting never falls
/// back to the second half alone: Random.secure throws if it has no source.
final class HedgedRandom {
  HedgedRandom(Uint8List secret, Uint8List context, [Random? system])
      : _system = system ?? Random.secure() {
    final salt = Uint8List(32);
    for (var i = 0; i < salt.length; i++) {
      salt[i] = _system.nextInt(256);
    }
    hmacSha256(secret, [_domain, context, salt], _key);
  }

  static final _domain = utf8.encode("threshold_recovery/hedge/1\n");

  final Random _system;
  final _key = secretBuffer(32);
  final _block = secretBuffer(32);
  final _counter = Uint8List(4);
  int _blocks = 0;
  int _left = 0;

  int nextByte() {
    if (_left == 0) {
      ByteData.sublistView(_counter).setUint32(0, _blocks++);
      hmacSha256(_key, [_counter], _block);
      _left = _block.length;
    }
    return _system.nextInt(256) ^ _block[--_left];
  }

  void dispose() {
    zeroize(_key);
    zeroize(_block);
  }
}
