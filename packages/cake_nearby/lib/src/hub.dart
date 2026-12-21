import "dart:async";

import "package:cake_nearby/src/radio.dart";
import "package:cake_nearby/src/transport.dart";
import "package:flutter/services.dart";

/// The coordinator's side of an interaction with several nearby devices.
///
/// Each other device gets its own link, and each link is an ordinary
/// [NearbyTransport]: run one [NearbySession] (as the initiator) per link,
/// with its own touch and verification code. Links are filled one at a time,
/// in the order their sessions start; the other devices use the usual
/// single-peer transport as responders. A link closes when its session ends,
/// so a feature that needs every device until the end keeps every session's
/// protocol running until then.
class NearbyHub {
  static final _channel = MethodChannel(nearbyChannelName(hub: true));
  static NearbyHub? _owner;

  final _links = <int, NearbyHubLink>{};
  var _next = 0;
  Future<void>? _starting;
  int _generation = 0;

  /// The native hub is shared. Concurrent links wait for the same startup.
  Future<void> start() {
    if (_owner != null && _owner != this) {
      return Future.error(StateError("Another nearby hub is active."));
    }
    _owner = this;
    return _starting ??= _start(_generation);
  }

  Future<void> _start(int generation) async {
    try {
      NearbyTelemetry.clearFailure();
      _channel.setMethodCallHandler(_handle);
      try {
        await _channel.invokeMethod<void>("start");
      } on PlatformException catch (error) {
        NearbyTelemetry.reportFailure(error.code);
        rethrow;
      }
      if (generation != _generation) throw StateError("Nearby hub stopped during startup.");
    } catch (_) {
      if (_owner == this && generation == _generation) {
        _owner = null;
        _starting = null;
        _channel.setMethodCallHandler(null);
      }
      rethrow;
    }
  }

  /// A transport for one more device.
  NearbyTransport newLink() {
    final link = NearbyHubLink._(this, _next++);
    _links[link.id] = link;
    return link;
  }

  Future<void> stop() async {
    for (final link in _links.values) {
      link._close();
    }
    _links.clear();
    if (_owner != this) return;
    _generation++;
    _owner = null;
    _starting = null;
    _channel.setMethodCallHandler(null);
    try {
      await _channel.invokeMethod<void>("stop");
    } on MissingPluginException {
      // Nothing to stop on platforms without the plugin.
    }
  }

  Future<void> _handle(MethodCall call) async {
    final args = call.arguments;
    final link = args is Map ? _links[args["link"]] : null;
    switch (call.method) {
      case "connected":
        link?._events.add(NearbyTransportEvent.connected);
      case "disconnected":
        link?._events.add(NearbyTransportEvent.disconnected);
      case "message":
        final data = (args as Map)["data"];
        if (data is Uint8List) {
          link?._incoming.add(data);
        }
      case "bump":
        // Only the link waiting for its touch acts on it.
        for (final l in _links.values) {
          l._events.add(NearbyTransportEvent.touched);
        }
      case "rssi":
        final id = args is Map ? args["link"] : null;
        NearbyTelemetry.reportRssi(args, link: id is int ? id : null);
      case "failed":
        if (args is Map) {
          NearbyTelemetry.reportFailure(args["code"]);
        }
        if (args is Map && args["link"] == -1) {
          for (final l in _links.values) {
            l._events.add(NearbyTransportEvent.unavailable);
          }
        } else {
          link?._events.add(NearbyTransportEvent.unavailable);
        }
    }
  }
}

/// One link of a [NearbyHub].
class NearbyHubLink implements NearbyTransport {
  NearbyHubLink._(this._hub, this.id);

  final NearbyHub _hub;
  final int id;
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();

  @override
  Stream<NearbyTransportEvent> get events => _events.stream;
  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  /// Asks the hub to connect this link to the next nearby device. [discover]
  /// must be true: the hub always discovers.
  @override
  Future<void> start({required bool discover}) async {
    if (!discover) {
      throw ArgumentError("A hub link always discovers.");
    }
    _checkOpen();
    await _hub.start();
    _checkOpen();
    await NearbyHub._channel.invokeMethod<void>("seek", {"link": id});
  }

  void _checkOpen() {
    if (_events.isClosed) throw StateError("Nearby hub link is closed.");
  }

  @override
  Future<void> send(Uint8List message) async {
    _checkOpen();
    if (NearbyHub._owner != _hub) throw StateError("Nearby hub is inactive.");
    await NearbyHub._channel.invokeMethod<void>("send", {"link": id, "data": message});
  }

  @override
  Future<void> stop() async {
    if (_events.isClosed) return;
    _hub._links.remove(id);
    _close();
    if (NearbyHub._owner != _hub) return;
    try {
      await NearbyHub._channel.invokeMethod<void>("close", {"link": id});
    } on MissingPluginException {
      // Nothing to close on platforms without the plugin.
    }
  }

  void _close() {
    if (!_events.isClosed) {
      _events.close();
    }
    if (!_incoming.isClosed) {
      _incoming.close();
    }
  }
}
