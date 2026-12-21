import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:threshold_recovery/threshold_recovery.dart';

// A synthetic high-entropy-key stand-in. In a wallet derive the actual
// public key and obtain its expected value from an independent record.
Uint8List demoIdentity(Uint8List key) =>
    Uint8List.fromList(sha256.convert(key).bytes);

Future<void> main() async {
  final key = Uint8List.fromList(List.generate(32, (i) => i));
  final identity = demoIdentity(key);
  final files =
      await ThresholdRecovery.split(secret: key, threshold: 2, total: 3);
  Uint8List? recovered;
  try {
    recovered = await ThresholdRecovery.recover(
        files: [files[2], files[0]],
        expectedPublicKey: identity,
        derivePublicKey: demoIdentity);
    if (recovered.length != 32 || recovered.last != 31)
      throw StateError('Recovery failed');
  } finally {
    zeroize(recovered);
    for (final file in files) {
      zeroize(file);
    }
  }
}
