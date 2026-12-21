import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;

// Public fixtures only. This slow arithmetic expands the binary polynomial
// and reduces it by long division, independently of the SDK implementation.
int _product(int a, int b) {
  var expanded = 0;
  for (var k = 0; k < 8; k++) {
    if ((b >> k).isOdd) expanded ^= a << k;
  }
  for (var k = 14; k >= 8; k--) {
    if ((expanded >> k).isOdd) expanded ^= 0x11b << (k - 8);
  }
  return expanded;
}

Uint8List _sample(int index, int threshold, int total, String label,
    {int tag = 0}) {
  final name = utf8.encode(label);
  final payload = List.generate(32, (byte) {
    var power = 1;
    var value = byte ^ tag;
    for (var degree = 1; degree < threshold; degree++) {
      power = _product(power, index);
      value ^= _product(power, (degree * 31 + byte * 13) & 255);
    }
    return value;
  });
  final head = [1, index, threshold, total];
  final body = [...name, ...payload];
  return Uint8List.fromList([
    ...head,
    name.length >> 8,
    name.length & 255,
    ...body,
    ...sha256.convert([...head, ...body]).bytes,
  ]);
}

void _check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> _reject<T extends Object>(Future<void> Function() body) async {
  try {
    await body();
  } catch (error) {
    if (error is T) return;
    rethrow;
  }
  throw StateError('Expected $T');
}

Future<void> formatContract() async {
  final expected = Uint8List.fromList(List.generate(32, (i) => i));
  final identity = demo.demoIdentity(expected);
  var checked = 0;
  for (final (t, n) in [
    (2, 5),
    (3, 5),
    (4, 5),
    (5, 5),
    (12, 16),
    (128, 255),
    (170, 255),
    (255, 255),
  ]) {
    final label = t == 12 ? 'L' * 1176 : '\uFEFFtest 🚲 第$t';
    final files = List.generate(n, (i) => _sample(n - i, t, n, label));
    _check(ThresholdRecovery.inspect(files.first).label == label, 'Label');
    final selections = n <= 5
        ? [
            for (var mask = 1; mask < 1 << n; mask++)
              [
                for (var i = 0; i < n; i++)
                  if ((mask >> i).isOdd) files[i]
              ],
          ]
        : [files.take(t).toList(), files];
    for (final subset in selections.where((items) => items.length >= t)) {
      final copies = subset.map(Uint8List.fromList).toList();
      final result = await ThresholdRecovery.recover(
          files: copies,
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity);
      _check(
          result.length == 32 &&
              result.indexed.every((entry) => entry.$1 == entry.$2),
          'Recovery');
      _check(copies.every((f) => f.every((b) => b == 0)), 'Ownership');
      zeroize(result);
      checked++;
    }
    for (final file in files) {
      zeroize(file);
    }
  }

  final mismatch = [
    _sample(1, 2, 3, 'a'),
    _sample(2, 2, 3, 'a'),
    _sample(3, 2, 3, 'a', tag: 1),
  ];
  await _reject<CorruptShareException>(() async {
    await ThresholdRecovery.recover(
        files: mismatch,
        expectedPublicKey: identity,
        derivePublicKey: (_) => throw StateError('Unexpected derivation'));
  });
  _check(mismatch.every((f) => f.every((b) => b == 0)), 'Extra share cleanup');
  for (final (size, t, n, label) in [
    (31, 2, 3, ''),
    (33, 2, 3, ''),
    (32, 1, 3, ''),
    (32, 3, 2, ''),
    (32, 2, 256, ''),
    (32, 2, 3, 'a' * (maxLabelBytes + 1)),
    (32, 2, 3, '\ud800'),
  ]) {
    final buffer = Uint8List(size + 2)..fillRange(0, size + 2, 73);
    final slice = Uint8List.sublistView(buffer, 1, size + 1);
    await _reject<ArgumentError>(() async {
      await ThresholdRecovery.split(
          secret: slice, threshold: t, total: n, label: label);
    });
    _check(
        buffer.first == 73 && buffer.last == 73 && slice.every((v) => v == 0),
        'Only the supplied view should be consumed');
  }
  final max = await ThresholdRecovery.split(
      secret: expected, threshold: 2, total: 2, label: '雪' * 391 + 'ab');
  for (final file in max) {
    _check(file.length == 70 + maxLabelBytes, 'UTF-8 length');
    zeroize(file);
  }
  print('PASS $checked independent v1 recoveries and input bounds');
}
