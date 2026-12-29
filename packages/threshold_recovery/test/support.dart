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

/// A file with a valid checksum for any header, even an impossible one. The
/// [head] of format 2 also holds the backup ID.
Uint8List shareFile(List<int> head, List<int> label, List<int> points) {
  final size = [label.length >> 8, label.length & 255];
  return Uint8List.fromList([
    ...head,
    ...size,
    ...label,
    ...points,
    ...sha256.convert([
      ...head,
      if (head.first != 1) ...size,
      ...label,
      ...points,
    ]).bytes,
  ]);
}

/// Gives a changed file a correct checksum, unless its lengths make no sense.
Uint8List reseal(Uint8List file) {
  final (start, points) = file.isNotEmpty && file[0] == 2 ? (22, 97) : (6, 32);
  final end = file.length - points - 32;
  if (end < start || file[start - 2] << 8 | file[start - 1] != end - start) {
    return file;
  }
  return shareFile(file.sublist(0, start - 2), file.sublist(start, end),
      file.sublist(end, end + points));
}

List<int> _mask(List<int> seed, List<int> data) => [
      for (final (i, byte) in data.indexed)
        byte ^ sha256.convert([...seed, 0, 0, 0, i ~/ 32]).bytes[i % 32],
    ];

/// EME-OAEP of RFC 8017 without its leading zero byte. The byte at [wrong], if
/// any, of the digest and marker is not what it should be.
List<int> oaep(List<int> message, List<int> label, List<int> seed,
    {int? wrong}) {
  final open = [...sha256.convert(label).bytes, 1, ...message];
  if (wrong != null) open[wrong] ^= 1;
  final body = _mask(seed, open);
  return [..._mask(body, seed), ...body];
}

/// Seed and message, or null if the encoding does not belong to [label].
(List<int>, List<int>)? oaepOpen(List<int> encoded, List<int> label) {
  final body = encoded.sublist(32);
  final seed = _mask(body, encoded.sublist(0, 32));
  final open = _mask(seed, body);
  final head = [...sha256.convert(label).bytes, 1];
  return same(open.sublist(0, 33), head) ? (seed, open.sublist(33)) : null;
}

/// A share of the secret 0, 1, ... 31, or of another one for each [tag]. Every
/// [tag] is also another backup in format 2, unless [id] says otherwise.
Uint8List sampleShare(int index, int threshold, int total, String label,
    {int tag = 0, int version = 1, int? id}) {
  final text = utf8.encode(label);
  final backup = [if (version == 2) ...List.filled(16, 90 ^ (id ?? tag))];
  final size = [text.length >> 8, text.length & 255];
  final secret = List.generate(32, (byte) => byte ^ tag);
  final payload = version == 1
      ? secret
      : oaep(secret, [2, 0, threshold, total, ...backup, ...size, ...text],
          List.generate(32, (i) => i * 7 + tag & 255));
  return shareFile(
      [version, index, threshold, total, ...backup],
      text,
      [
        for (final (i, byte) in payload.indexed)
          () {
            var power = 1;
            var value = byte;
            for (var degree = 1; degree < threshold; degree++) {
              power = product(power, index);
              value ^= product(power, (degree * 31 + i * 13) & 255);
            }
            return value;
          }(),
      ]);
}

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
