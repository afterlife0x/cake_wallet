import "dart:math" show Random;
import "dart:typed_data";
import "package:cake_recovery_engine/cake_recovery_engine.dart";

Future<void> main() async {
  // Stand-in for a writable, adapter-owned spending key.
  final random = Random.secure();
  final key = Uint8List(32);
  final engine = CakeRecoveryEngine();
  final files = <Uint8List>[];
  final shares = <CakeShare>[];
  Uint8List? recovered;
  try {
    for (var i = 0; i < key.length; i++) {
      key[i] = random.nextInt(256);
    }
    shares.addAll(
      await engine.splitSecret(
        secret: key,
        threshold: 2,
        totalShares: 3,
        userLabel: "Wallet",
      ),
    );
    for (final share in shares) {
      files.add(share.toBytes());
    }
    // The application can now encrypt and hand out each share separately.
    recovered = await engine.combineShares([shares[2], shares[0]]);
    // Pass recovered to the appropriate wallet adapter here.
  } finally {
    zeroize(key);
    zeroize(recovered);
    for (final file in files) {
      zeroize(file);
    }
    for (final share in shares) {
      share.dispose();
    }
  }
}
