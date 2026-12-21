import "dart:async";

import "package:flutter/foundation.dart";

/// The native transport that carries Nearby, chosen when the app is built.
enum NearbyTransportKind {
  /// iOS MultipeerConnectivity, the iOS default.
  multipeer,

  /// DNS-SD and TCP on the local network: the Android default, opt-in on iOS.
  lan,

  /// Bluetooth LE GATT on both platforms (docs/bluetooth.md). Android 12+.
  ble,
}

/// The transport for this build: `--dart-define=CAKE_NEARBY_TRANSPORT=ble|lan|multipeer`.
/// Without it the defaults stay as they were: iOS uses Multipeer unless built with
/// `CAKE_NEARBY_LAN=true`, Android uses the local network.
NearbyTransportKind get nearbyTransportKind => resolveNearbyTransport(
      const String.fromEnvironment("CAKE_NEARBY_TRANSPORT"),
      lanFlag: const bool.fromEnvironment("CAKE_NEARBY_LAN"),
      platform: defaultTargetPlatform,
    );

/// The rule behind [nearbyTransportKind]. Android has no Multipeer, so `multipeer` means the
/// local network there. An unknown value keeps the defaults (and fails an assert in debug).
@visibleForTesting
NearbyTransportKind resolveNearbyTransport(
  String chosen, {
  required bool lanFlag,
  required TargetPlatform platform,
}) {
  final ios = platform == TargetPlatform.iOS;
  switch (chosen) {
    case "ble":
      return NearbyTransportKind.ble;
    case "lan":
      return NearbyTransportKind.lan;
    case "multipeer":
      return ios ? NearbyTransportKind.multipeer : NearbyTransportKind.lan;
    case "":
      break;
    default:
      assert(false, "Unknown CAKE_NEARBY_TRANSPORT: $chosen");
  }
  return ios && !lanFlag ? NearbyTransportKind.multipeer : NearbyTransportKind.lan;
}

/// The method channel of [kind] on [platform], for one peer or for the hub.
@visibleForTesting
String nearbyChannelFor(NearbyTransportKind kind, TargetPlatform platform, {bool hub = false}) {
  final base = switch (kind) {
    NearbyTransportKind.ble => "cake.nearby.ble",
    // Android's local network transport has always used the plain channel.
    NearbyTransportKind.lan when platform == TargetPlatform.iOS => "cake.nearby.lan",
    _ => "cake.nearby",
  };
  return hub ? "$base.hub" : base;
}

/// The method channel of this build's transport.
String nearbyChannelName({bool hub = false}) =>
    nearbyChannelFor(nearbyTransportKind, defaultTargetPlatform, hub: hub);

/// Where a signal strength reading comes from. The two are different scales and must not be
/// compared with each other: the same phones can differ by 10 to 25 dB between them.
enum NearbyRssiSource {
  /// An advertisement heard while scanning.
  advertisement,

  /// A reading on an open connection.
  link,
}

/// One signal strength reading from the Bluetooth transport, for diagnostics only: nothing in
/// the session or the touch gesture depends on it. Only the side that scans (the initiator, the
/// hub) reports readings; the waiting side has no way to read them.
@immutable
class NearbyRssi {
  const NearbyRssi({required this.source, required this.rssi, this.link, this.peer});

  final NearbyRssiSource source;

  /// dBm.
  final int rssi;

  /// The hub link the reading belongs to. Null for a single link, and for an advertisement
  /// from a phone that is not linked yet.
  final int? link;

  /// A per-session number for a phone that is not linked yet, to tell candidates apart.
  final int? peer;

  @override
  String toString() => "NearbyRssi(${source.name}, $rssi dBm, link: $link, peer: $peer)";
}

/// Diagnostics from the native transports, kept apart from the session so that no flow
/// depends on them.
abstract final class NearbyTelemetry {
  static final _rssi = StreamController<NearbyRssi>.broadcast();
  static final _failure = ValueNotifier<String?>(null);

  /// Signal strength readings (Bluetooth transport only).
  static Stream<NearbyRssi> get rssi => _rssi.stream;

  /// The last reason a transport could not start or stopped working, when the platform gave
  /// one: bluetooth-off, bluetooth-permission, bluetooth-unsupported, bluetooth-unavailable.
  /// A host can turn it into a specific message next to the generic failure.
  static ValueListenable<String?> get lastFailure => _failure;

  /// Reads an `rssi` event. [link] is the hub link, or null for a single link.
  static void reportRssi(Object? args, {int? link}) {
    if (args is! Map) {
      return;
    }
    final value = args["rssi"];
    final source = switch (args["source"]) {
      "advertisement" => NearbyRssiSource.advertisement,
      "link" => NearbyRssiSource.link,
      _ => null,
    };
    if (value is! int || source == null) {
      return;
    }
    final peer = args["peer"];
    _rssi.add(
      NearbyRssi(
        source: source,
        rssi: value,
        link: link != null && link >= 0 ? link : null,
        peer: peer is int ? peer : null,
      ),
    );
  }

  /// Records a Bluetooth failure code from a `failed` event or a start error. Anything else
  /// (a cancelled start, an older transport's codes) is ignored.
  static void reportFailure(Object? code) {
    if (code is String && code.startsWith("bluetooth-")) {
      _failure.value = code;
    }
  }

  /// Forgets the last failure, for example when a new session starts.
  static void clearFailure() => _failure.value = null;
}
