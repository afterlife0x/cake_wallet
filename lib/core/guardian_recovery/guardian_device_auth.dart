import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:local_auth_android/local_auth_android.dart';

/// Device owner confirmation on Android before a Guardian is sent to Cupcake,
/// where iOS asks for Face ID or the passcode (`authorize` on
/// `com.cake_wallet/guardians` in AppDelegate.swift).
///
/// Opening and exporting Guardians need only Cake's own authentication of the
/// Guardians screen (its PIN, or the biometrics enabled in Cake), on both
/// platforms (see GuardianArchive).
///
/// Session: reused for five minutes, ended when the app goes to the background
/// and on a duress wipe, as on iOS. Android may accept a class 2 (weak)
/// biometric here, and the session also ends when another activity covers the
/// app (the share sheet, the screen lock pad), so Android can ask more often,
/// never less.
abstract final class GuardianDeviceAuth {
  static const sessionLifetime = Duration(minutes: 5);
  static DateTime? _since;
  static Future<bool>? _inFlight;
  static AppLifecycleListener? _lifecycle;

  /// True once the device owner has confirmed within [sessionLifetime].
  /// Concurrent requests share one prompt. Android only.
  static Future<bool> android() {
    final since = _since;
    if (since != null && DateTime.now().difference(since) < sessionLifetime) {
      return Future.value(true);
    }
    _since = null;
    return _inFlight ??= _prompt().whenComplete(() => _inFlight = null);
  }

  static Future<bool> _prompt() async {
    _lifecycle ??= AppLifecycleListener(onPause: endSession);
    try {
      final confirmed = await LocalAuthAndroid().authenticate(
        localizedReason: 'Access your Guardians',
        authMessages: const <AuthMessages>[],
        options: const AuthenticationOptions(biometricOnly: false, useErrorDialogs: false),
      );
      if (confirmed) _since = DateTime.now();
      return confirmed;
    } on PlatformException {
      // No screen lock, a lockout or no usable sensor: like iOS, no access.
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Ends the confirmation, for example on a duress wipe.
  static void endSession() => _since = null;
}
