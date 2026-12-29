import "dart:typed_data";

import "memory.dart";
import "sha256.dart";

// EME-OAEP of RFC 8017, section 7.1, with SHA-256 and MGF1-SHA-256, for a
// 32-byte message and without the constant zero byte at the front. Used here as
// an all-or-nothing transform (Boyko, CRYPTO 1999) and not for RSA: whoever
// misses part of the encoding learns nothing about the message, and a changed
// encoding or label is noticed.

/// Seed, digest of the label, marker and message.
const oaepBytes = 32 + 32 + 1 + 32;

/// Writes the [oaepBytes] encoding of [message]. [seed] must be random.
void oaepEncode(
    Uint8List message, Uint8List label, Uint8List seed, Uint8List output) {
  final head = Uint8List.sublistView(output, 0, 32);
  final body = Uint8List.sublistView(output, 32, oaepBytes);
  sha256([label], Uint8List.sublistView(body, 0, 32));
  body[32] = 1;
  body.setRange(33, 65, message);
  head.setRange(0, 32, seed);
  _mask(head, body);
  _mask(body, head);
}

/// Writes the message to [output] and returns true, or returns false and leaves
/// [output] alone when the encoding does not belong to [label].
bool oaepDecode(Uint8List encoded, Uint8List label, Uint8List output) {
  final work = secretCopy(encoded);
  final expected = Uint8List(32);
  try {
    final head = Uint8List.sublistView(work, 0, 32);
    final body = Uint8List.sublistView(work, 32, oaepBytes);
    _mask(body, head);
    _mask(head, body);
    sha256([label], expected);
    var difference = body[32] ^ 1;
    for (var i = 0; i < 32; i++) {
      difference |= body[i] ^ expected[i];
    }
    if (difference != 0) return false;
    output.setRange(0, 32, body, 33);
    return true;
  } finally {
    zeroize(work);
  }
}

/// XORs MGF1(seed) into [target].
void _mask(Uint8List seed, Uint8List target) {
  final counter = Uint8List(4);
  final block = secretBuffer(32);
  try {
    for (var i = 0; i < target.length; i++) {
      if (i % 32 == 0) {
        counter[3] = i ~/ 32;
        sha256([seed, counter], block);
      }
      target[i] ^= block[i % 32];
    }
  } finally {
    zeroize(block);
  }
}
