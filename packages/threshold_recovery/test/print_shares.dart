// Prints backups of synthetic keys as JSON for recover_test.py.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

Future<void> main() async {
  final random = Random(7);
  final backups = <Map<String, Object>>[];
  for (final version in [1, 2]) {
    for (final (t, n, label) in [
      (2, 3, ''),
      (3, 5, 'Familia 🚲'),
      (5, 9, '\uFEFF'),
      (16, 16, 'L' * maxLabelBytes),
      (100, 255, 'large'),
    ]) {
      final secret =
          Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
      final expected = base64.encode(secret);
      final files = await ThresholdRecovery.split(
          secret: secret,
          threshold: t,
          total: n,
          label: label,
          formatVersion: version);
      backups.add({
        'threshold': t,
        'secret': expected,
        'files': [for (final file in files) base64.encode(file)],
      });
    }
  }
  print(jsonEncode(backups));
}
