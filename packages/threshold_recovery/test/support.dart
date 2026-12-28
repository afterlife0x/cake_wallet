import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// Everything here is independent of the SDK, including the arithmetic: it
// expands the binary polynomial and reduces it by long division, once for every
// pair, because some tests need millions of products.
int product(int a, int b) => _products[a << 8 | b];

final _products = Uint8List.fromList([
  for (var pair = 0; pair < 65536; pair++) _divide(pair >> 8, pair & 255),
]);

int _divide(int a, int b) {
  var expanded = 0;
  for (var k = 0; k < 8; k++) {
    if ((b >> k).isOdd) expanded ^= a << k;
  }
  for (var k = 14; k >= 8; k--) {
    if ((expanded >> k).isOdd) expanded ^= 0x11b << (k - 8);
  }
  return expanded;
}

int reciprocal(int a) {
  for (var candidate = 1; candidate < 256; candidate++) {
    if (product(a, candidate) == 1) return candidate;
  }
  throw StateError('Zero has no reciprocal');
}

/// A v1 file with a valid checksum for any header, even an impossible one.
Uint8List fileV1(List<int> head, List<int> label, List<int> payload) =>
    Uint8List.fromList([
      ...head,
      label.length >> 8,
      label.length & 255,
      ...label,
      ...payload,
      ...sha256.convert([...head, ...label, ...payload]).bytes,
    ]);

/// A v1 share of the secret 0, 1, ... 31, or of another one for each [tag].
Uint8List sampleShare(int index, int threshold, int total, String label,
        {int tag = 0}) =>
    fileV1(
        [1, index, threshold, total],
        utf8.encode(label),
        List.generate(32, (byte) {
          var power = 1;
          var value = byte ^ tag;
          for (var degree = 1; degree < threshold; degree++) {
            power = product(power, index);
            value ^= product(power, (degree * 31 + byte * 13) & 255);
          }
          return value;
        }));

/// The secret behind [sampleShare].
Uint8List sampleSecret() => Uint8List.fromList(List.generate(32, (i) => i));

void check(bool ok, String what) {
  if (!ok) throw StateError('Contract failed: $what');
}

bool wiped(Iterable<Uint8List> buffers) =>
    buffers.every((buffer) => buffer.every((byte) => byte == 0));

bool same(List<int> a, List<int> b) =>
    a.length == b.length && a.indexed.every((e) => e.$2 == b[e.$1]);

/// Runs [body], which must fail with [E], and returns the error.
Future<E> rejects<E extends Object>(
    String what, Future<void> Function() body) async {
  try {
    await body();
  } catch (error) {
    if (error is E) return error;
    throw StateError('$what: expected $E, got ${error.runtimeType}: $error');
  }
  throw StateError('$what: expected $E, but it succeeded');
}
