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
  for (final (t, n) in [(2, 3), (3, 5), (5, 9)]) {
    final basis = _basis(t);
    final values = List.generate(t, (_) => <int>{});
    final payloads = <String>{};
    var repeats = 0;
    for (var trial = 0; trial < trials; trial++) {
      final files = await ThresholdRecovery.split(
          secret: Uint8List.fromList(expected), threshold: t, total: n);
      check(files.length == n, 'Share count');
      // Empty label, so the share starts at offset 6.
      payloads.add(files.first.sublist(6, 38).join(','));
      for (var byte = 0; byte < 32; byte++) {
        final coefficients = [
          for (var d = 0; d < t; d++)
            [
              for (var i = 0; i < t; i++)
                product(files[i][6 + byte], basis[i][d]),
            ].reduce((a, b) => a ^ b),
        ];
        check(coefficients.first == expected[byte], 'Constant term');
        for (var d = 1; d < t; d++) {
          values[d].add(coefficients[d]);
          if (d > 1 && coefficients[d] == coefficients[d - 1]) repeats++;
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
    check(repeats < 64 * t, 'Coefficients of $t/$n are not independent');
    check(payloads.length == trials, 'Repeated randomness');
  }
  print('PASS split polynomials are random and of full degree');
}
