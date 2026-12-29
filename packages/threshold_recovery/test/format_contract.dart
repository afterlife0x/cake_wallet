import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

Future<void> formatContract() async {
  // Public fixtures only.
  final expected = sampleSecret();
  final identity = demo.demoIdentity(expected);
  var checked = 0;
  for (final version in [1, 2]) {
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
      final label = switch (t) {
        5 => '\uFEFF',
        12 => 'L' * 1176,
        _ => '\uFEFFtest 🚲 第$t',
      };
      final files = List.generate(
          n, (i) => sampleShare(n - i, t, n, label, version: version));
      check(ThresholdRecovery.inspect(files.first).label == label, 'Label');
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
        check(
            result.length == 32 &&
                result.indexed.every((entry) => entry.$1 == entry.$2),
            'Recovery');
        check(copies.every((f) => f.every((b) => b == 0)), 'Ownership');
        zeroize(result);
        checked++;
      }
      for (final file in files) {
        zeroize(file);
      }
    }
  }

  final mismatch = [
    sampleShare(1, 2, 3, 'a'),
    sampleShare(2, 2, 3, 'a'),
    sampleShare(3, 2, 3, 'a', tag: 1),
  ];
  await rejects<CorruptShareException>('CorruptShareException', () async {
    await ThresholdRecovery.recover(
        files: mismatch,
        expectedPublicKey: identity,
        derivePublicKey: (_) => throw StateError('Unexpected derivation'));
  });
  check(mismatch.every((f) => f.every((b) => b == 0)), 'Extra share cleanup');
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
    await rejects<ArgumentError>('ArgumentError', () async {
      await ThresholdRecovery.split(
          secret: slice, threshold: t, total: n, label: label);
    });
    check(buffer.first == 73 && buffer.last == 73 && slice.every((v) => v == 0),
        'Only the supplied view should be consumed');
  }
  for (final (version, size) in [(1, 70), (2, 151)]) {
    final max = await ThresholdRecovery.split(
        secret: sampleSecret(),
        threshold: 2,
        total: 2,
        label: '雪' * 364 + 'ab',
        formatVersion: version);
    for (final file in max) {
      check(file.length == size + maxLabelBytes, 'UTF-8 length');
      // Still one version 40 level-Q QR code as padded Base64url.
      check((file.length + 2) ~/ 3 * 4 <= 1663, 'QR capacity');
      zeroize(file);
    }
  }
  for (final version in [0, 3]) {
    await rejects<ArgumentError>(
        'unknown version',
        () => ThresholdRecovery.split(
            secret: sampleSecret(),
            threshold: 2,
            total: 2,
            formatVersion: version));
  }
  print('PASS $checked independent recoveries and input bounds');
}
