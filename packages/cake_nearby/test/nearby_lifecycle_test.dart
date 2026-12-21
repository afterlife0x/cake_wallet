import "dart:async";
import "dart:typed_data";

import "package:cake_nearby/cake_nearby.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

class _Driver implements NearbyTransport {
  final startup = Completer<void>();
  final notifications = StreamController<NearbyTransportEvent>.broadcast();
  final frames = StreamController<Uint8List>.broadcast();
  int stops = 0;
  bool invoked = false;

  @override
  Stream<NearbyTransportEvent> get events => notifications.stream;
  @override
  Stream<Uint8List> get incoming => frames.stream;

  @override
  Future<void> start({required bool discover}) {
    invoked = true;
    return startup.future;
  }

  @override
  Future<void> send(Uint8List message) async {}

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("cake.nearby");
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  late Completer<void> ready;
  late NearbyIosTransport first;
  late NearbyIosTransport second;

  setUp(() {
    first = NearbyIosTransport();
    second = NearbyIosTransport();
    ready = Completer<void>();
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == "start") {
        await ready.future;
      }
      return null;
    });
  });

  tearDown(() async {
    await first.stop();
    await second.stop();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test("a second link cannot stop or send over the active one", () async {
    ready.complete();
    await first.start(discover: true);
    await expectLater(second.start(discover: false), throwsStateError);
    await second.stop();
    await expectLater(second.send(Uint8List(1)), throwsStateError);
    await first.send(Uint8List(1));
    expect(calls, ["start", "send"]);
  });

  test("a late start cannot detach a successor", () async {
    final pending = expectLater(first.start(discover: true), throwsStateError);
    await Future<void>.delayed(Duration.zero);
    final old = ready;
    await first.stop();
    ready = Completer<void>()..complete();
    await second.start(discover: true);
    old.complete();
    await pending;
    await first.stop();
    await second.send(Uint8List(1));
    expect(calls, ["start", "stop", "start", "send"]);
  });

  test("failed start releases the method handler for retry", () async {
    final pending = expectLater(first.start(discover: false), throwsA(isA<PlatformException>()));
    ready.completeError(PlatformException(code: "failed"));
    await pending;
    ready = Completer<void>()..complete();
    await second.start(discover: false);
    await second.stop();
    expect(calls, ["start", "start", "stop"]);
  });

  for (final event in ["timeout", "cancel", "error", "closed"]) {
    test("the session releases a stalled driver on $event", () async {
      final driver = _Driver();
      final session = NearbySession(
        role: NearbyRole.initiator,
        purpose: "test.lifecycle/1",
        timeout: event == "timeout" ? const Duration(milliseconds: 80) : const Duration(seconds: 5),
        transport: driver,
      );
      final reason = switch (event) {
        "timeout" => NearbyFailure.timeout,
        "cancel" => NearbyFailure.cancelled,
        _ => NearbyFailure.disconnected,
      };
      final pending = expectLater(
        session.run((_) async => fail("No pairing expected")).timeout(const Duration(seconds: 2)),
        throwsA(isA<NearbyException>().having((e) => e.failure, "reason", reason)),
      );
      expect(driver.invoked, isTrue);
      switch (event) {
        case "cancel":
          await session.cancel();
        case "error":
          driver.notifications.addError(StateError("no radio"));
        case "closed":
          await driver.frames.close();
      }
      await pending;
      driver.startup.completeError(StateError("late start failure"));
      await Future<void>.delayed(Duration.zero);
      expect(driver.stops, 1);
      expect(driver.notifications.hasListener, isFalse);
      expect(driver.frames.hasListener, isFalse);
      await driver.notifications.close();
      await driver.frames.close();
    });
  }
}
