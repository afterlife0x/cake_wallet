import 'dart:convert';
import 'dart:typed_data';

import 'package:threshold_recovery/threshold_recovery.dart';

import '../example/recover.dart' as demo;
import 'core_contract.dart';
import 'format_contract.dart';
import 'hostile_contract.dart';
import 'interop_contract.dart';
import 'split_contract.dart';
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
    check(ThresholdRecovery.inspect(files[1]) ==
        (version: 1, index: 2, threshold: 2, total: 3, label: '雪'));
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
