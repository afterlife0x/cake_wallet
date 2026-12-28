// Feeds hostile files to the public API and reports every outcome that the
// documentation does not name. Arguments: seed and seconds.
//
//   dart compile exe tool/audit/fuzz.dart -o build/fuzz
//   build/fuzz 1 20 & build/fuzz 2 20 & wait
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

import '../../example/recover.dart' as demo;
import '../../test/support.dart';

late final Random random;
final problems = <String, int>{};

void problem(String what) => problems[what] = (problems[what] ?? 0) + 1;

int pick(List<int> values) => values[random.nextInt(values.length)];

/// Gives a damaged file a correct checksum, so that it reaches later checks.
Uint8List forgeChecksum(Uint8List file) {
  final body = file.length - 70;
  if (body < 0 || file[4] << 8 | file[5] != body) return file;
  return fileV1(file.sublist(0, 4), file.sublist(6, 6 + body),
      file.sublist(6 + body, 38 + body));
}

Uint8List damage(Uint8List source) {
  var file = Uint8List.fromList(source);
  for (var round = random.nextInt(4); round >= 0; round--) {
    final at = file.isEmpty ? 0 : random.nextInt(file.length);
    switch (random.nextInt(6)) {
      case 0 when file.isNotEmpty:
        file[at] = random.nextInt(256);
      case 1 when file.length > 6:
        file[at % 6] = pick([0, 1, 2, 3, 127, 128, 254, 255]);
      case 2 when file.length > 70:
        file[6 + at % (file.length - 70)] = pick([0xc0, 0xe2, 0xed, 0xf8, 255]);
      case 3:
        file = Uint8List.fromList(file.sublist(0, at));
      case 4:
        file = Uint8List.fromList([...file, ...List.filled(1 + at % 9, at)]);
      case _:
        file = forgeChecksum(file);
    }
  }
  return random.nextBool() ? forgeChecksum(file) : file;
}

Future<void> main(List<String> arguments) async {
  final seed = int.parse(arguments[0]);
  random = Random(seed);
  final identity = demo.demoIdentity(sampleSecret());
  final backups = [
    for (final (t, n, label) in [
      (2, 3, ''),
      (2, 3, ''),
      (3, 5, 'x'),
      (2, 3, '雪🚲'),
      (4, 7, 'L' * 300),
    ])
      (
        t,
        await ThresholdRecovery.split(
            secret: sampleSecret(),
            threshold: t,
            total: n,
            label: label,
            expectedPublicKey: identity,
            derivePublicKey: demo.demoIdentity)
      ),
  ];
  var inspected = 0;
  var sets = 0;
  var recovered = 0;
  var robust = 0;
  final clock = Stopwatch()..start();
  while (clock.elapsed.inSeconds < int.parse(arguments[1])) {
    final (threshold, files) = backups[random.nextInt(backups.length)];
    for (final file in files) {
      inspected++;
      try {
        final info = ThresholdRecovery.inspect(damage(file));
        if (info.version != 1 ||
            info.index < 1 ||
            info.index > info.total ||
            info.threshold < 2 ||
            info.threshold > info.total) {
          problem('impossible fields accepted');
        }
      } on FormatException {
        // Documented.
      } on CorruptShareException {
        // Documented.
      } catch (error) {
        problem('inspect threw ${error.runtimeType}');
      }
    }

    // Half good, a quarter damaged and a quarter from a random backup.
    var good = 0;
    final supplied = <Uint8List>[];
    for (final file in files) {
      final other = backups[random.nextInt(backups.length)].$2;
      supplied.add(switch (random.nextInt(4)) {
        0 => damage(file),
        1 => Uint8List.fromList(other[random.nextInt(other.length)]),
        _ => Uint8List.fromList(file),
      });
      if (same(supplied.last, file)) good++;
    }
    final again = [for (final file in supplied) Uint8List.fromList(file)];
    sets++;
    try {
      final secret = await ThresholdRecovery.recover(
          files: supplied,
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity);
      recovered++;
      if (!same(secret, sampleSecret())) problem('WRONG SECRET');
    } on FormatException {
      // Documented, like all the others.
    } on CorruptShareException {
    } on InsufficientSharesException {
    } on IncompatibleSharesException {
    } on DuplicateShareException {
    } on IdentityMismatch {
    } catch (error) {
      problem('recover threw ${error.runtimeType}');
    }
    try {
      final result = await ThresholdRecovery.recoverRobust(
          files: again,
          expectedPublicKey: identity,
          derivePublicKey: demo.demoIdentity);
      robust++;
      if (!same(result.secret, sampleSecret())) problem('WRONG SECRET, robust');
      // All backups hold the same key, so another one may be the match.
      if (result.rejected.length > again.length - 2) {
        problem('blamed too many files');
      }
    } on InsufficientSharesException {
      if (good >= threshold) problem('robust failed with enough good files');
    } on IdentityMismatch {
      if (good >= threshold) problem('robust failed with enough good files');
    } catch (error) {
      problem('robust threw ${error.runtimeType}');
    }
    if (!wiped([...supplied, ...again])) problem('input not wiped');
  }
  print('seed $seed: $inspected files and $sets sets; $recovered recovered, '
      '$robust with robust recovery; '
      'problems: ${problems.isEmpty ? 'none' : problems}');
  if (problems.isNotEmpty) exitCode = 1;
}
