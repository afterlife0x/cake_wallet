import "dart:async";
import "dart:typed_data";

import "package:cake_nearby/src/radio.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

/// Events from the radio and motion layer.
enum NearbyTransportEvent { connected, disconnected, touched, unavailable }

/// An untrusted, ordered transport between two devices.
abstract interface class NearbyTransport {
  Stream<NearbyTransportEvent> get events;
  Stream<Uint8List> get incoming;

  /// Starts discovering ([discover] true) or advertising for one peer.
  Future<void> start({required bool discover});
  Future<void> send(Uint8List message);
  Future<void> stop();
}

// iOS keeps the original transport until the host opts into LAN discovery
// (CAKE_NEARBY_LAN) or picks one with CAKE_NEARBY_TRANSPORT: see radio.dart.
bool get useNearbyLan =>
    nearbyTransportKind == NearbyTransportKind.lan && defaultTargetPlatform == TargetPlatform.iOS;
final _channel = MethodChannel(nearbyChannelName());

/// Native transport with an optional accelerometer gesture.
class NearbyPlatformTransport implements NearbyTransport {
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();

  static bool get supported => !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android);

  @override
  Stream<NearbyTransportEvent> get events => _events.stream;
  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  // The plugin has a single MethodChannel handler for this transport.
  // An old session may finish after a new transport has taken ownership.
  static NearbyPlatformTransport? _owner;
  int _generation = 0;

  @override
  Future<void> start({required bool discover}) async {
    if (_owner != null) {
      throw StateError("A nearby link is already active.");
    }
    _owner = this;
    final generation = ++_generation;
    try {
      _channel.setMethodCallHandler((call) async {
        if (_owner != this || _generation != generation) {
          return;
        }
        switch (call.method) {
          case "connected":
            _events.add(NearbyTransportEvent.connected);
          case "disconnected":
            _events.add(NearbyTransportEvent.disconnected);
          case "bump":
            _events.add(NearbyTransportEvent.touched);
          case "failed":
            NearbyTelemetry.reportFailure(call.arguments);
            _events.add(NearbyTransportEvent.unavailable);
          case "rssi":
            NearbyTelemetry.reportRssi(call.arguments);
          case "message":
            final data = call.arguments;
            if (data is Uint8List) {
              _incoming.add(data);
            }
        }
      });
      NearbyTelemetry.clearFailure();
      try {
        await _channel.invokeMethod<void>("start", discover ? "discover" : "advertise");
      } on PlatformException catch (error) {
        NearbyTelemetry.reportFailure(error.code);
        rethrow;
      }
      if (_owner != this || _generation != generation) {
        throw StateError("Nearby link stopped during startup.");
      }
    } catch (_) {
      if (_owner == this && _generation == generation) {
        _owner = null;
        _channel.setMethodCallHandler(null);
      }
      rethrow;
    }
  }

  @override
  Future<void> send(Uint8List message) async {
    if (_owner != this) {
      throw StateError("Nearby link is inactive.");
    }
    await _channel.invokeMethod<void>("send", message);
  }

  @override
  Future<void> stop() async {
    if (_owner != this) {
      return;
    }
    _owner = null;
    _generation++;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>("stop");
    } on MissingPluginException {
      // Nothing to stop on platforms without the plugin.
    }
  }
}

/// Compatibility name for existing clients.
typedef NearbyIosTransport = NearbyPlatformTransport;

/// Named haptic patterns that follow the nearby animation. Silent where
/// the plugin is not available.
abstract final class NearbyHaptics {
  static const pulse = "pulse";
  static const approach = "approach";
  static const connect = "connect";
  static const tick = "tick";
  static const success = "success";
  static const error = "error";

  static Future<void> play(String pattern) async {
    if (!NearbyPlatformTransport.supported) return;
    try {
      await _channel.invokeMethod<void>("haptic", pattern);
    } on MissingPluginException {
      // Haptics are optional.
    } on PlatformException {
      // Haptics are optional.
    }
  }
}
