/// Threshold (FROST) Monero multisig. See docs/multisig.md.
library cake_multisig;

import 'package:flutter/services.dart';

import 'package:monero_multisig/advanced.dart';
import 'package:monero_multisig/monero_multisig.dart';

export 'package:monero_multisig/advanced.dart';

export 'src/group/nearby.dart';

/// Loads the shared native runtime once.
class CakeMultisig {
  static Future<void> ensureInitialized() => MoneroMultisig.initialize();
}

/// Why [MultisigKeystore] refused.
enum KeystoreFailure {
  /// No supported hardware keystore.
  unavailable,

  /// The device owner cancelled the prompt.
  cancelled,

  /// The device owner was not authenticated.
  authentication,

  /// [MultisigKeystore.create] found a key already.
  exists,

  /// [MultisigKeystore.unlock] found no key: it was never created on this
  /// device, it was wiped, or the device passcode was turned off while an
  /// earlier version's key was in use (iOS deleted that key; the current one
  /// does not depend on a passcode). Only this means the key, and every share
  /// it sealed, is gone: restore each group from its backup file.
  missing,

  /// The key could not be read right now (the device is locked, or the
  /// keychain is briefly unavailable). The key is not lost: try again once
  /// the device is unlocked. Never treat this as [missing].
  locked,

  /// Anything else.
  storage,
}

class KeystoreException implements Exception {
  const KeystoreException(this.failure, this.message);

  final KeystoreFailure failure;
  final String message;

  @override
  String toString() => 'KeystoreException(${failure.name}): $message';
}

/// The wrapping key that encrypts this device's multisig secrets at rest.
///
/// On iOS it is wrapped with a Secure Enclave key that only works while the
/// device is unlocked and never leaves the device; turning the passcode off
/// does not delete it. Opening it shows no prompt of its own: like the app's
/// wallets, the groups sit behind the app's lock, and the app confirms every
/// signature (`MultisigStore.authorize`). The app's duress wipe calls
/// [wipe]. Android wraps the key with a hardware-backed Android Keystore
/// key and stores the sealed record outside backup. Dart only handles a
/// single-use token, never the key itself.
class MultisigKeystore {
  static const _channel = MethodChannel('cake_multisig/keystore');

  /// Whether this device can hold the key.
  static Future<bool> available() => _guard(() async {
        return await _channel.invokeMethod<bool>('available') ?? false;
      }, onMissingPlugin: false);

  /// Whether a key was created on this device.
  static Future<bool> exists() => _guard(() async {
        return await _channel.invokeMethod<bool>('exists') ?? false;
      }, onMissingPlugin: false);

  /// Creates the key. Refused if one exists: it may protect stored records.
  static Future<WrappingKeyHandle> create() => _claim('create', null);

  /// Opens the key. [reason] is shown only for a key made by an earlier
  /// version, which asked for the device owner: once, as it moves to the
  /// current key.
  static Future<WrappingKeyHandle> unlock(String reason) =>
      _claim('unlock', reason);

  /// Deletes the key. Records it protected can no longer be opened.
  static Future<void> wipe() =>
      _enqueue(() => _guard(() => _channel.invokeMethod<void>('wipe')));

  // The native runtime has a single pending deposit. Keep the deposit and
  // its claim together on the host isolate, including when a call fails.
  static Future<void> _tail = Future.value();

  static Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<WrappingKeyHandle> _claim(String method, String? reason) =>
      _enqueue(
        () => _guard(() async {
          await CakeMultisig.ensureInitialized();
          final token = await _channel.invokeMethod<int>(method, reason);
          if (token == null || token <= 0) {
            throw const KeystoreException(
              KeystoreFailure.storage,
              'No token returned',
            );
          }
          return WrappingKeyHandle.claim(token: token);
        }),
      );

  static Future<T> _guard<T>(
    Future<T> Function() action, {
    T? onMissingPlugin,
  }) async {
    try {
      return await action();
    } on MissingPluginException {
      if (onMissingPlugin != null) return onMissingPlugin;
      throw const KeystoreException(
        KeystoreFailure.unavailable,
        'Not supported on this platform',
      );
    } on PlatformException catch (e) {
      final failure = KeystoreFailure.values.firstWhere(
        (f) => f.name == e.code,
        orElse: () => KeystoreFailure.storage,
      );
      throw KeystoreException(failure, e.message ?? e.code);
    }
  }
}
