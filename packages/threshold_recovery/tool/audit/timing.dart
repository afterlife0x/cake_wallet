// Looks for run times that depend on secrets, with the fixed-versus-random test
// of dudect (Reparaz, Balasch and Verbauwhede, 2017). A value of |t| above 4.5
// is evidence of a leak. One control leaks on purpose and must show it. The
// other compares equal kinds of input and must not.
//
// Run it alone on an idle computer. The argument is the number of seconds for
// each function, and more seconds find smaller leaks:
//
//   dart compile exe tool/audit/timing.dart -o build/timing && build/timing 5
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:threshold_recovery/src/gf256.dart';
import 'package:threshold_recovery/src/hedged_random.dart';
import 'package:threshold_recovery/src/memory.dart' show withSteadyTiming;
import 'package:threshold_recovery/src/oaep.dart';
import 'package:threshold_recovery/src/sha256.dart';

final random = Random();
var sink = 0;

/// A cheap generator, so that only the code under test takes time.
final class _Cheap implements Random {
  int _state = 1;

  @override
  int nextInt(int max) => _state = (_state * 5 + 77) & 255;

  @override
  bool nextBool() => throw UnsupportedError('Not used');

  @override
  double nextDouble() => throw UnsupportedError('Not used');
}

/// |t| of the difference between two sets of measurements.
double welch(List<int> a, List<int> b) {
  // A cutoff that leaves nothing of one kind separates the two completely.
  if (a.length < 2 || b.length < 2) return double.infinity;
  double mean(List<int> v) => v.fold(0.0, (sum, x) => sum + x) / v.length;
  double error(List<int> v, double m) =>
      v.fold(0.0, (sum, x) => sum + (x - m) * (x - m)) /
      (v.length - 1) /
      v.length;
  final ma = mean(a);
  final mb = mean(b);
  if (ma == mb) return 0;
  return (ma - mb).abs() / sqrt(error(a, ma) + error(b, mb));
}

/// Largest |t| of [run] between inputs of zeros and random ones, over three
/// cutoffs that drop measurements disturbed by the system. With [alike] both
/// kinds are random, so there is nothing to find.
///
/// Every measurement has a new input in a random place. With a fixed collection
/// each input has tiny differences of its own, which add up to a false alarm
/// after millions of measurements.
double measure(String name, int length, void Function(Uint8List) run,
    {bool alike = false}) {
  const slots = 512;
  final inputs = Uint8List(slots * 256);
  final isFixed = List.filled(slots, false);
  final current = Uint8List(length);
  final fixed = <int>[];
  final varied = <int>[];
  final clock = Stopwatch()..start();
  for (var batch = 0; clock.elapsedMilliseconds < seconds * 1000; batch++) {
    for (var slot = 0; slot < slots; slot++) {
      isFixed[slot] = random.nextBool();
      for (var i = 0; i < length; i++) {
        final byte = random.nextInt(256);
        inputs[slot * 256 + i] = isFixed[slot] && !alike ? 0 : byte;
      }
    }
    for (var slot = 0; slot < slots; slot++) {
      current.setRange(0, length, inputs, slot * 256);
      final start = clock.elapsedTicks;
      run(current);
      final ticks = clock.elapsedTicks - start;
      if (batch > 10) (isFixed[slot] ? fixed : varied).add(ticks);
    }
  }
  final sorted = [...fixed, ...varied]..sort();
  var worst = 0.0;
  for (final part in [0.5, 0.8, 0.95]) {
    final limit = sorted[(sorted.length * part).floor()];
    worst = max(
        worst,
        welch(fixed.where((v) => v <= limit).toList(),
            varied.where((v) => v <= limit).toList()));
  }
  print('${name.padRight(42)} |t| = ${worst.toStringAsFixed(1).padLeft(8)}  '
      '${sorted.length} runs');
  return worst;
}

int branchingMultiply(int a, int b) {
  var product = 0;
  while (b != 0) {
    if (b.isOdd) product ^= a;
    a = (a << 1) ^ (a > 127 ? 0x11b : 0);
    b >>= 1;
  }
  return product;
}

late final int seconds;

void main(List<String> args) {
  seconds = args.isEmpty ? 5 : int.parse(args.first);
  exitCode = withSteadyTiming(_measureAll); // As every operation on a secret.
}

int _measureAll() {
  final value = Uint8List(32);
  final shares = Uint8List(96);
  final encoded = Uint8List(oaepBytes);
  final line = Interpolation(Uint8List.fromList([1, 2, 3]));
  void interpolate(Uint8List v) {
    line.evaluate(v, value);
    sink ^= value[0];
  }

  final results = [
    measure('multiply', 256, (v) {
      for (final byte in v) {
        sink ^= multiply(byte, 7) ^ multiply(7, byte);
      }
    }),
    measure('interpolation', 96, interpolate),
    measure('sharing', 32, (v) {
      final cheap = _Cheap();
      sharePoints(v, 3, 3, () => cheap.nextInt(256), shares);
      sink ^= shares[0];
    }),
    measure('OAEP encoding', 32, (v) {
      oaepEncode(v, value, value, encoded);
      sink ^= encoded[0];
    }),
    measure('OAEP decoding', 97, (v) {
      sink ^= oaepDecode(v, value, value) ? 1 : 0;
    }),
    measure('SHA-256', 100, (v) {
      sha256([v], value);
      sink ^= value[0];
    }),
    measure('hedged generator', 32, (v) {
      final hedged = HedgedRandom(v, Uint8List(4), _Cheap());
      for (var i = 0; i < 64; i++) {
        sink ^= hedged.nextByte();
      }
      hedged.dispose();
    }),
  ];
  final quiet = measure('control without a leak', 96, interpolate, alike: true);
  final control = measure('control that leaks: branching multiply', 256, (v) {
    for (final byte in v) {
      sink ^= branchingMultiply(7, byte);
    }
  });
  if (sink == 1 << 40) print(sink);
  if (!(control > 4.5 && quiet <= 4.5)) {
    print('A control failed, so this run proves nothing');
    return 2;
  }
  if (!results.every((t) => t <= 4.5)) {
    print('A run time may depend on secrets. Repeat on an idle computer');
    return 1;
  }
  print('PASS no timing dependence detected');
  return 0;
}
