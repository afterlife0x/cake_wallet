// Fault injection confined to the JIT test. Keep mutation out of the public API.
// JIT-only reflection deliberately avoids a production mutation hook.
// ignore: deprecated_member_use
import "dart:mirrors";
import "dart:typed_data";
import "package:cake_recovery_engine/cake_recovery_engine.dart";

Future<void> main() async {
  final engine = CakeRecoveryEngine();
  final shares = await engine.splitSecret(
    secret: Uint8List(32)..fillRange(0, 32, 9),
    threshold: 2,
    totalShares: 3,
    userLabel: "test",
  );
  final library = reflectClass(CakeShare).owner as LibraryMirror;
  Uint8List internal(CakeShare s) =>
      reflect(s).getField(MirrorSystem.getSymbol("_bytes", library)).reflectee as Uint8List;
  final observed = shares.map(internal).toList();
  observed.last[15] ^= 1;
  try {
    await engine.combineShares(shares);
    throw StateError("Corrupted surplus share accepted");
  } on CorruptShareException {
    if (!observed.every((b) => b.every((v) => v == 0))) {
      throw StateError("Internal buffers survived failure");
    }
  }
}
