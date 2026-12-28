import "dart:typed_data";

import "memory.dart";

// SHA-256 (FIPS 180-4) and HMAC (RFC 2104) that wipe their working memory.
// package:crypto leaves its input in garbage-collected buffers, so every share
// stayed readable after the caller had wiped it. Tests compare both.

const _initial = <int>[
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, //
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
];

const _constants = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, //
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

/// Writes the digest of the concatenated [parts] to [output] (32 bytes).
void sha256(List<Uint8List> parts, Uint8List output) {
  final hash = _Sha256();
  try {
    parts.forEach(hash.add);
    hash.finish(output);
  } finally {
    hash.dispose();
  }
}

/// Writes HMAC-SHA-256 to [output] (32 bytes). [key] has at most 64 bytes.
void hmacSha256(Uint8List key, List<Uint8List> parts, Uint8List output) {
  if (key.length > 64)
    throw ArgumentError("Expected a key of 64 bytes or less");
  final pad = secretBuffer(64);
  final inner = secretBuffer(32);
  try {
    for (var i = 0; i < 64; i++) {
      pad[i] = 0x36 ^ (i < key.length ? key[i] : 0);
    }
    sha256([pad, ...parts], inner);
    for (var i = 0; i < 64; i++) {
      pad[i] ^= 0x36 ^ 0x5c;
    }
    sha256([pad, inner], output);
  } finally {
    zeroize(pad);
    zeroize(inner);
  }
}

final class _Sha256 {
  _Sha256() {
    _state.setAll(0, _initial);
  }

  /// Everything derived from the input, in one place that is easy to wipe.
  final _memory = secretBuffer(32 + 256 + 64);
  late final _state = Uint32List.sublistView(_memory, 0, 32);
  late final _schedule = Uint32List.sublistView(_memory, 32, 288);
  late final _block = Uint8List.sublistView(_memory, 288);
  int _used = 0;
  int _length = 0;

  void add(Uint8List data) {
    _length += data.length;
    for (var i = 0; i < data.length; i++) {
      _block[_used++] = data[i];
      if (_used == 64) _compress();
    }
  }

  void finish(Uint8List output) {
    final bytes = _length;
    _block[_used++] = 0x80;
    if (_used > 56) {
      _block.fillRange(_used, 64, 0);
      _compress();
    }
    _block.fillRange(_used, 56, 0);
    // Two halves: JavaScript has no 64-bit integers.
    final view = ByteData.sublistView(_block);
    view.setUint32(56, bytes ~/ 0x20000000);
    view.setUint32(60, (bytes << 3) & 0xffffffff);
    _compress();
    final result = ByteData.sublistView(output);
    for (var i = 0; i < 8; i++) {
      result.setUint32(i * 4, _state[i]);
    }
  }

  void dispose() => zeroize(_memory);

  static int _rotate(int x, int n) =>
      (x >>> n) | ((x << (32 - n)) & 0xffffffff);

  void _compress() {
    _used = 0;
    final w = _schedule;
    final view = ByteData.sublistView(_block);
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final x = w[i - 15];
      final y = w[i - 2];
      w[i] = w[i - 16] +
          (_rotate(x, 7) ^ _rotate(x, 18) ^ (x >>> 3)) +
          w[i - 7] +
          (_rotate(y, 17) ^ _rotate(y, 19) ^ (y >>> 10));
    }
    var a = _state[0], b = _state[1], c = _state[2], d = _state[3];
    var e = _state[4], f = _state[5], g = _state[6], h = _state[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotate(e, 6) ^ _rotate(e, 11) ^ _rotate(e, 25);
      final t1 = h + s1 + (g ^ (e & (f ^ g))) + _constants[i] + w[i];
      final s0 = _rotate(a, 2) ^ _rotate(a, 13) ^ _rotate(a, 22);
      final t2 = s0 + ((a & b) | (c & (a | b)));
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + t2) & 0xffffffff;
    }
    _state[0] += a;
    _state[1] += b;
    _state[2] += c;
    _state[3] += d;
    _state[4] += e;
    _state[5] += f;
    _state[6] += g;
    _state[7] += h;
  }
}
