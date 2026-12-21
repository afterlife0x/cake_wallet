/// Secure short-range interactions between two nearby devices.
///
/// - [NearbyTransport]: the untrusted radio link (local network, Bluetooth LE or iOS
///   MultipeerConnectivity, chosen with [nearbyTransportKind]).
/// - [NearbyPairing]: commit-reveal key exchange, verification code and an
///   AES-256-GCM [NearbyVerifiedChannel] bound to a purpose.
/// - [NearbySession]: discovery, the touch gesture, pairing and a feature
///   protocol, as one flow with observable [NearbyState].
/// - [NearbyExperience]: the full-screen animation and haptics for a session.
library;

export "package:nearby_protocol/nearby_protocol.dart";

export "src/hub.dart";
export "src/radio.dart" show NearbyRssi, NearbyRssiSource, NearbyTelemetry, NearbyTransportKind, nearbyTransportKind;
export "src/session.dart";
export "src/transport.dart";
export "src/ui/nearby_brand.dart";
export "src/ui/nearby_experience.dart" show NearbyExperience, NearbyLabels;
export "src/ui/symbols.dart";
