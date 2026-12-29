import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'support.dart';

// Recovery alone cannot show that split hides the secret: constant or
// low-degree polynomials also interpolate correctly. Rebuild the polynomials
// from the written shares, independently of the SDK arithmetic.

/// Lagrange basis polynomials for x = 1..count, lowest degree first.
List<List<int>> _basis(int count) => [
      for (var i = 1; i <= count; i++)
        () {
          var poly = [1];
          for (var j = 1; j <= count; j++) {
            if (j == i) continue;
            final scale = reciprocal(i ^ j);
            final next = List.filled(poly.length + 1, 0);
            for (var d = 0; d < poly.length; d++) {
              next[d] ^= product(product(poly[d], j), scale);
              next[d + 1] ^= product(poly[d], scale);
            }
            poly = next;
          }
          return poly;
        }(),
    ];

Future<void> splitContract() async {
  const trials = 40;
  final expected = List.generate(32, (i) => i);
  final identity = demo.demoIdentity(Uint8List.fromList(expected));
  for (final (t, n, version) in [
    (2, 3, 1),
    (3, 5, 1),
    (5, 9, 1),
    (2, 3, 2),
    (3, 5, 2),
  ]) {
    // Empty label, so the points start right after its length.
    final (start, size) = version == 1 ? (6, 32) : (22, 97);
    // Values seen in each byte of the backup ID and the OAEP seed.
    final fresh = List.generate(version == 1 ? 0 : 48, (_) => <int>{});
    final basis = _basis(t);
    final values = List.generate(t, (_) => <int>{});
    final payloads = <String>{};
    var repeats = 0;
    for (var trial = 0; trial < trials; trial++) {
      final files = await ThresholdRecovery.split(
          secret: Uint8List.fromList(expected),
          threshold: t,
          total: n,
          formatVersion: version);
      check(files.length == n, 'Share count');
      payloads.add(files.first.sublist(start, start + size).join(','));
      final shared = <int>[];
      for (var byte = 0; byte < size; byte++) {
        final coefficients = [
          for (var d = 0; d < t; d++)
            [
              for (var i = 0; i < t; i++)
                product(files[i][start + byte], basis[i][d]),
            ].reduce((a, b) => a ^ b),
        ];
        shared.add(coefficients.first);
        for (var d = 1; d < t; d++) {
          values[d].add(coefficients[d]);
          if (d > 1 && coefficients[d] == coefficients[d - 1]) repeats++;
        }
      }
      if (version == 1) {
        check(same(shared, expected), 'Constant term');
      } else {
        // The header of any file with a zero index is the OAEP label.
        final label = files[t - 1].sublist(0, start)..[1] = 0;
        final (seed, message) = oaepOpen(shared, label)!;
        check(same(message, expected), 'Constant term');
        for (final (i, byte) in [...label.skip(4).take(16), ...seed].indexed) {
          fresh[i].add(byte);
        }
      }
      // Supplying every share also checks the surplus points.
      final result = await ThresholdRecovery.recover(
          files: files,
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity);
      check(result.indexed.every((e) => e.$2 == expected[e.$1]), 'Recovery');
      zeroize(result);
    }
    // 1280 uniform draws per degree miss fewer than two of 256 values on
    // average, and neighbouring degrees agree about five times. These limits
    // leave a negligible chance of a false alarm.
    for (var d = 1; d < t; d++) {
      check(values[d].length >= 230,
          'Degree $d of $t/$n is not uniform (${values[d].length} values)');
    }
    // Forty uniform draws have 37 different values on average.
    check(fresh.every((seen) => seen.length > 20), 'Every byte must vary');
    check(repeats < 64 * t, 'Coefficients of $t/$n are not independent');
    check(payloads.length == trials, 'Repeated randomness');
  }
  print('PASS split polynomials are random and of full degree');
}
