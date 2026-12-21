// Run with "dart compile exe benchmark/recovery.dart" for stable local results.
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

Uint8List _identity(Uint8List key) =>
    Uint8List.fromList(sha256.convert(key).bytes);

Future<void> main() async {
  for (final (threshold, total) in [
    (2, 3),
    (3, 5),
    (10, 15),
    (170, 255),
    (255, 255)
  ]) {
    final elapsed = <int>[];
    for (var trial = 0; trial < 7; trial++) {
      final key = Uint8List.fromList(List.generate(32, (i) => i + trial));
      final identity = _identity(key);
      final files = await ThresholdRecovery.split(
        secret: key,
        threshold: threshold,
        total: total,
      );
      final watch = Stopwatch()..start();
      final recovered = await ThresholdRecovery.recover(
          files: files.reversed.toList(),
          expectedPublicKey: identity,
          derivePublicKey: _identity);
      watch.stop();
      zeroize(recovered);
      elapsed.add(watch.elapsedMicroseconds);
    }
    elapsed.sort();
    print('$threshold/$total median of seven recoveries in us = ' +
        elapsed[3].toString());
  }
}
