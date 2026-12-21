import "dart:async";

import "package:cake_nearby/cake_nearby.dart";
import "package:cake_nearby/src/radio.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("transport selection", () {
    NearbyTransportKind pick(String chosen, TargetPlatform platform, {bool lan = false}) =>
        resolveNearbyTransport(chosen, lanFlag: lan, platform: platform);

    test("without CAKE_NEARBY_TRANSPORT the defaults do not change", () {
      expect(pick("", TargetPlatform.iOS), NearbyTransportKind.multipeer);
      expect(pick("", TargetPlatform.iOS, lan: true), NearbyTransportKind.lan);
      expect(pick("", TargetPlatform.android), NearbyTransportKind.lan);
      expect(pick("", TargetPlatform.android, lan: true), NearbyTransportKind.lan);
    });

    test("this build's transport and channels", () {
      // `flutter test` runs as Android. Run once more with --dart-define=CAKE_NEARBY_TRANSPORT=ble.
      if (const String.fromEnvironment("CAKE_NEARBY_TRANSPORT") == "ble") {
        expect(nearbyTransportKind, NearbyTransportKind.ble);
        expect(nearbyChannelName(), "cake.nearby.ble");
        expect(nearbyChannelName(hub: true), "cake.nearby.ble.hub");
      } else {
        expect(nearbyTransportKind, NearbyTransportKind.lan);
        expect(nearbyChannelName(), "cake.nearby");
        expect(nearbyChannelName(hub: true), "cake.nearby.hub");
      }
    });

    test("the define wins over CAKE_NEARBY_LAN", () {
      expect(pick("ble", TargetPlatform.iOS, lan: true), NearbyTransportKind.ble);
      expect(pick("ble", TargetPlatform.android), NearbyTransportKind.ble);
      expect(pick("lan", TargetPlatform.iOS), NearbyTransportKind.lan);
      expect(pick("multipeer", TargetPlatform.iOS, lan: true), NearbyTransportKind.multipeer);
      // Android has no Multipeer.
      expect(pick("multipeer", TargetPlatform.android), NearbyTransportKind.lan);
    });

    test("an unknown value fails an assert", () {
      expect(() => pick("wifi", TargetPlatform.iOS), throwsA(isA<AssertionError>()));
    });

    test("channel names", () {
      String name(NearbyTransportKind kind, TargetPlatform platform, {bool hub = false}) =>
          nearbyChannelFor(kind, platform, hub: hub);
      expect(name(NearbyTransportKind.multipeer, TargetPlatform.iOS), "cake.nearby");
      expect(name(NearbyTransportKind.lan, TargetPlatform.iOS), "cake.nearby.lan");
      expect(name(NearbyTransportKind.lan, TargetPlatform.android), "cake.nearby");
      expect(name(NearbyTransportKind.ble, TargetPlatform.iOS), "cake.nearby.ble");
      expect(name(NearbyTransportKind.ble, TargetPlatform.android, hub: true), "cake.nearby.ble.hub");
      expect(name(NearbyTransportKind.lan, TargetPlatform.iOS, hub: true), "cake.nearby.lan.hub");
      expect(name(NearbyTransportKind.multipeer, TargetPlatform.iOS, hub: true), "cake.nearby.hub");
    });
  });

  group("telemetry", () {
    test("readings keep their scale and ignore malformed events", () async {
      final readings = <NearbyRssi>[];
      final subscription = NearbyTelemetry.rssi.listen(readings.add);
      NearbyTelemetry.reportRssi({"source": "advertisement", "rssi": -61, "peer": 3});
      NearbyTelemetry.reportRssi({"source": "link", "rssi": -48}, link: 2);
      NearbyTelemetry.reportRssi({"source": "advertisement", "rssi": -70}, link: -1);
      NearbyTelemetry.reportRssi({"source": "radar", "rssi": -50});
      NearbyTelemetry.reportRssi({"source": "link", "rssi": "-50"});
      NearbyTelemetry.reportRssi(null);
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      expect(readings, hasLength(3));
      expect(readings[0].source, NearbyRssiSource.advertisement);
      expect(readings[0].peer, 3);
      expect(readings[0].link, isNull);
      expect(readings[1].source, NearbyRssiSource.link);
      expect(readings[1].link, 2);
      expect(readings[2].link, isNull);
    });

    test("only Bluetooth failure codes are kept", () {
      NearbyTelemetry.clearFailure();
      NearbyTelemetry.reportFailure("cancelled");
      expect(NearbyTelemetry.lastFailure.value, isNull);
      NearbyTelemetry.reportFailure("bluetooth-off");
      expect(NearbyTelemetry.lastFailure.value, "bluetooth-off");
      NearbyTelemetry.reportFailure(null);
      expect(NearbyTelemetry.lastFailure.value, "bluetooth-off");
      NearbyTelemetry.clearFailure();
      expect(NearbyTelemetry.lastFailure.value, isNull);
    });
  });

  group("hub events", () {
    const channel = MethodChannel("cake.nearby.hub");
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late NearbyHub hub;
    PlatformException? startError;

    setUp(() {
      hub = NearbyHub();
      startError = null;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == "start" && startError != null) {
          throw startError!;
        }
        return null;
      });
    });
    tearDown(() async {
      await hub.stop();
      messenger.setMockMethodCallHandler(channel, null);
    });

    Future<void> fromNative(String method, Object? args) async {
      final done = Completer<void>();
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, args)),
        (_) => done.complete(),
      );
      await done.future;
    }

    test("a refused start records its code", () async {
      startError = PlatformException(code: "bluetooth-permission");
      await expectLater(hub.start(), throwsA(isA<PlatformException>()));
      expect(NearbyTelemetry.lastFailure.value, "bluetooth-permission");
    });

    test("rssi and failure codes reach telemetry; failure still ends every link", () async {
      final link = hub.newLink();
      final events = <NearbyTransportEvent>[];
      link.events.listen(events.add);
      await link.start(discover: true);
      expect(NearbyTelemetry.lastFailure.value, isNull, reason: "a new start forgets the last failure");

      final readings = <NearbyRssi>[];
      final subscription = NearbyTelemetry.rssi.listen(readings.add);
      await fromNative("rssi", {"link": 0, "source": "link", "rssi": -52});
      await fromNative("rssi", {"link": -1, "source": "advertisement", "rssi": -66, "peer": 1});
      await fromNative("failed", {"link": -1, "code": "bluetooth-off"});
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(readings.map((r) => (r.source, r.link, r.peer)), [
        (NearbyRssiSource.link, 0, null),
        (NearbyRssiSource.advertisement, null, 1),
      ]);
      expect(NearbyTelemetry.lastFailure.value, "bluetooth-off");
      expect(events, [NearbyTransportEvent.unavailable]);
    });
  });
}
