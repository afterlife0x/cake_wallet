import 'dart:convert';
import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'core_contract.dart';
import 'format_contract.dart';
import 'hostile_contract.dart';
import 'interop_contract.dart';
import 'split_contract.dart';
import 'support.dart' hide check;
import 'wipe_contract.dart';

void check(bool ok) {
  if (!ok) throw StateError('Contract failed');
}

Future<void> main() async {
  await demo.main();
  await coreContract();
  await formatContract();
  await splitContract();
  await hostileContract();
  await interopContract();
  if (const bool.fromEnvironment('threshold_recovery.track_buffers')) {
    await wipeContract();
  }
  // Frozen v1 encoding of f(x) = 0xff + 0x80 * x at 2 and 3 over GF(256).
  final known = Uint8List(32)..fillRange(0, 32, 255);
  final golden = await ThresholdRecovery.recover(
      files: [
        base64.decode(
            'AQICAwAA5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OTk5OSXrS5kgmvD7RzLAdDm9Eyzz8ZqNtW9xCBWiEF2a0TxVg=='),
        base64.decode(
            'AQMCAwAAZGRkZGRkZGRkZGRkZGRkZGRkZGRkZGRkZGRkZGRkZGQh6PFNY3DF9yN/sF/SOxWVBDwmjoOgNETJeaoLq78LrQ=='),
      ],
      expectedPublicKey: demo.demoIdentity(known),
      derivePublicKey: demo.demoIdentity);
  check(golden.every((byte) => byte == 255));
  // Frozen format 2 files 2 and 3 of 3, written by a separate Python program.
  final golden2 = await ThresholdRecovery.recover(
      files: [
        base64.decode(
            'AgICA6ChoqOkpaanqKmqq6ytrq8ABnYyIOKck9DKzIkY5NgKM6Kn3F9qdC/IWLp7'
            'TTDsLCW81oZmC7SxeQXzifP+3ladSXwUEaUEC+QULZJOPa/oTY/GmkOwmfJRWPav'
            'yoAdygM2CilYtG4d7pjVt0yYOIM/eYJO3II/lJSxcdAbvraIiMobMPGAPr0mESI9'
            'gw73DQaTKJQWFrvHfw=='),
        base64.decode(
            'AgMCA6ChoqOkpaanqKmqq6ytrq8ABnYyIOKck52gSy3ZOiMSBvDIUPasly/VYu0P'
            '3J4nxCCe6dofnQdhlA/UzZKARe5Iu3M4WMOHq1nO2oZ/c8Rg6E0ZZlqGyoLc8jFL'
            'y54mknakpeWxsk1ds+JCA512M6t6G/3SZVTMhLmkN3m75KLERSSELlXvXzAxQT8L'
            'O0aExc3FiGi+vZARZA=='),
      ],
      expectedPublicKey: demo.demoIdentity(sampleSecret()),
      derivePublicKey: demo.demoIdentity);
  check(same(golden2, sampleSecret()));
  zeroize(golden);
  zeroize(known);
  for (final failure in [
    'format',
    'identity',
    'callback',
    'duplicate',
    'few',
    'empty',
    'success'
  ]) {
    final key = Uint8List(32)..fillRange(0, 32, 99);
    final expected = demo.demoIdentity(key);
    final files = await ThresholdRecovery.split(
        secret: key, threshold: 2, total: 3, label: '雪');
    check(key.every((b) => b == 0));
    final info = ThresholdRecovery.inspect(files[1]);
    check(info ==
        (
          version: 2,
          index: 2,
          threshold: 2,
          total: 3,
          label: '雪',
          backupId: info.backupId
        ));
    if (failure == 'format') files[1][0] = 0;
    if (failure == 'identity') expected[0] ^= 1;
    final inputs = switch (failure) {
      'duplicate' => [files[0], files[0]],
      'few' => [files.first],
      _ => files
    };
    Uint8List? borrowed;
    Uint8List? derived;
    Object? error;
    try {
      final recovery = ThresholdRecovery.recover(
          files: inputs,
          expectedPublicKey: failure == 'empty' ? Uint8List(0) : expected,
          derivePublicKey: (key) {
            borrowed = key;
            if (failure == 'callback') throw StateError('Adapter failed');
            return derived = demo.demoIdentity(key);
          });
      expected.fillRange(0, expected.length, 0);
      final result = await recovery;
      check(result.every((b) => b == 99));
      zeroize(result);
    } catch (e) {
      error = e;
    }
    check(switch (failure) {
      'format' => error is FormatException,
      'identity' => error is IdentityMismatch,
      'callback' => error is StateError && borrowed != null,
      'duplicate' || 'empty' => error is ArgumentError,
      'few' => error is InsufficientSharesException,
      _ => error == null
    });
    check(inputs.every((f) => f.every((b) => b == 0)));
    check(borrowed?.every((b) => b == 0) ?? true);
    check(derived?.every((b) => b == 0) ?? true);
    for (final file in files) {
      zeroize(file);
    }
  }
  print('PASS threshold recovery contracts');
}
