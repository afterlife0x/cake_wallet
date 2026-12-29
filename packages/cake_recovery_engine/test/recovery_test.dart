// Standalone test runner. All data used here is synthetic.
import "dart:convert";
import "dart:io";
import "dart:typed_data";
import "package:cake_recovery_engine/cake_recovery_engine.dart";
import "package:crypto/crypto.dart";

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

Future<void> rejects<T>(Future<void> Function() operation) async {
  try {
    await operation();
  } catch (e) {
    if (e is T) return;
    rethrow;
  }
  throw StateError("Expected exception of type $T");
}

bool same(List<int> a, List<int> b) =>
    a.length == b.length && Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
bool wiped(Uint8List bytes) => bytes.every((v) => v == 0);
final original = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));
Future<List<CakeShare>> split(
  CakeRecoveryEngine engine, {
  int t = 2,
  int n = 3,
  String label = "Café",
}) async {
  final copy = Uint8List.fromList(original);
  final shares = await engine.splitSecret(
    secret: copy,
    threshold: t,
    totalShares: n,
    userLabel: label,
    // The checks below read the bytes of format 1. The SDK tests cover both.
    formatVersion: 1,
  );
  check(wiped(copy), "split must consume the key");
  return shares;
}

Future<void> main(List<String> args) async {
  final dart = CakeRecoveryEngine();
  // Every 3-of-5 selection must survive serialization, independent of order.
  final set = await split(dart, t: 3, n: 5);
  final files = set.map((share) => share.toBytes()).toList();
  for (final share in set) {
    share.dispose();
  }
  try {
    var subsets = 0;
    for (var a = 0; a < 3; a++) {
      for (var b = a + 1; b < 4; b++) {
        for (var c = b + 1; c < 5; c++) {
          final selected = [c, a, b].map((i) => CakeShare.fromBytes(files[i])).toList();
          final recovered = await dart.combineShares(selected);
          try {
            check(same(recovered, original), "3-of-5 subset");
            check(selected.every((s) => wiped(s.shareBytes)), "subset cleanup");
          } finally {
            zeroize(recovered);
          }
          subsets++;
        }
      }
    }
    check(subsets == 10, "all 3-of-5 combinations");
  } finally {
    for (final file in files) {
      zeroize(file);
    }
  }
  final engines = [dart];
  for (final writer in engines) {
    for (final reader in engines) {
      for (final t in [2, 3, 12, 255]) {
        final shares = await split(writer, t: t, n: t == 255 ? 255 : t + 1);
        final subset = shares.reversed.take(t).toList();
        final recovered = await reader.combineShares(subset);
        check(same(recovered, original), "threshold $t");
        check(
          subset.every((s) => wiped(s.shareBytes) && wiped(s.checksum)),
          "consumed subset",
        );
        for (final s in shares) {
          s.dispose();
        }
        zeroize(recovered);
      }
    }
  }

  final shares = await split(dart);
  final raw = shares.first.toBytes();
  final label = utf8.encode("Café");
  check(
    same(raw.take(6).toList(), [1, 1, 2, 3, 0, label.length]),
    "wire header",
  );
  check(
    same(
      raw.sublist(raw.length - 32),
      sha256.convert(
        [...raw.take(4), ...raw.skip(6).take(label.length + 32)],
      ).bytes,
    ),
    "checksum coverage",
  );
  check(same(CakeShare.fromBytes(raw).toBytes(), raw), "serialization");
  final copy = shares.first.shareBytes..fillRange(0, 32, 0);
  check(wiped(copy) && same(shares.first.toBytes(), raw), "defensive copy");
  for (final bad in [
    raw.sublist(1),
    Uint8List.fromList([...raw, 0]),
    Uint8List.fromList(raw)..[0] = 2,
  ]) {
    await rejects<FormatException>(() async {
      CakeShare.fromBytes(bad);
    });
  }
  for (final offset in [6, raw.length - 33, raw.length - 1]) {
    final bad = Uint8List.fromList(raw);
    bad[offset] ^= 1;
    await rejects<CorruptShareException>(() async {
      CakeShare.fromBytes(bad);
    });
  }
  await rejects<InsufficientSharesException>(() async {
    await dart.combineShares([shares.first]);
  });
  check(wiped(shares.first.shareBytes), "threshold error cleanup");
  await rejects<CorruptShareException>(() async {
    await dart.combineShares([shares[1], shares[2], shares.first]);
  });
  check(shares.every((s) => wiped(s.shareBytes)), "corrupt extra cleanup");
  final duplicate = await split(dart);
  await rejects<ArgumentError>(() async {
    await dart.combineShares([duplicate[0], duplicate[0]]);
  });
  final other = await split(dart, label: "Otro");
  await rejects<ArgumentError>(() async {
    await dart.combineShares([duplicate[1], other[2]]);
  });
  for (final s in [...duplicate, ...other]) {
    s.dispose();
  }
  for (final (size, t, n) in [
    (32, 1, 3),
    (32, 2, 256),
    (31, 2, 3),
    (32, 3, 2),
  ]) {
    final key = Uint8List(size)..fillRange(0, size, 9);
    await rejects<ArgumentError>(() async {
      await dart.splitSecret(
        secret: key,
        threshold: t,
        totalShares: n,
        userLabel: "",
      );
    });
    check(wiped(key), "invalid input cleanup");
  }

  for (final label in [
    "a" * 19,
    "b" * 20,
    "c" * 27,
    "d" * 28,
    "e" * 92,
    "\uFEFFá😀",
  ]) {
    final batch = await split(dart, label: label);
    try {
      final wire = batch.first.toBytes();
      final body = wire.sublist(6, wire.length - 32);
      check(
        same(
          wire.sublist(wire.length - 32),
          sha256.convert([...wire.take(4), ...body]).bytes,
        ),
        "SHA-256 padding boundary",
      );
      final restored = CakeShare.fromBytes(wire);
      check(restored.userLabel == label, "UTF-8 fidelity");
      restored.dispose();
    } finally {
      for (final share in batch) {
        share.dispose();
      }
    }
  }
  await rejects<ArgumentError>(() async {
    await split(dart, label: "a" * 1176);
  });
  final one = await split(dart);
  final two = await split(dart);
  check(
    !same(one.first.shareBytes, two.first.shareBytes),
    "independent coefficients",
  );
  for (final s in [...one, ...two]) {
    s.dispose();
  }

  // Independent polynomial f(x)=0xff + 0x80*x. At x=2 reduction uses 0x11b.
  CakeShare point(int x, int y) {
    final fields = [1, x, 2, 3];
    final bytes = List.filled(32, y);
    return CakeShare.fromBytes(
      Uint8List.fromList([
        ...fields,
        0,
        0,
        ...bytes,
        ...sha256.convert([...fields, ...bytes]).bytes,
      ]),
    );
  }

  check(
    (await dart.combineShares([point(2, 0xe4), point(3, 0x64)])).every((v) => v == 255),
    "GF vector",
  );
  final verifier = CakeRecoveryEngine(
    derivePublicKey: (secret) => Uint8List.fromList(secret.reversed.toList()),
  );
  final expected = Uint8List.fromList(original.reversed.toList());
  check(
    verifier.verifyReconstructedSecret(original, expected),
    "adapter verification",
  );
  expected[31] ^= 1;
  check(
    !verifier.verifyReconstructedSecret(original, expected),
    "public-key mismatch",
  );
  final view = Uint8List.fromList([3, 4, 5]);
  zeroize(Uint8List.sublistView(view, 1, 2));
  zeroize(null);
  check(same(view, [3, 0, 5]), "wipe only the view");
  stdout.writeln("Recovery tests passed");
}
