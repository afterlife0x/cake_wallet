import "dart:async";

import "package:cake_nearby/cake_nearby.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("cake.nearby.hub");
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late NearbyHub hub;
  final calls = <String>[];
  late Completer<void> ready;

  setUp(() {
    hub = NearbyHub();
    ready = Completer<void>();
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == "start") await ready.future;
      return null;
    });
  });
  tearDown(() async {
    await hub.stop();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test("two links wait for the same native startup", () async {
    final pending = Future.wait([
      hub.newLink().start(discover: true),
      hub.newLink().start(discover: true),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(calls, ["start"]);
    ready.complete();
    await pending;
    expect(calls, ["start", "seek", "seek"]);
  });

  test("closing a pending link cannot consume the next discovery", () async {
    final cancelled = hub.newLink();
    final live = hub.newLink();
    final failed = expectLater(cancelled.start(discover: true), throwsStateError);
    final started = live.start(discover: true);
    await cancelled.stop();
    ready.complete();
    await Future.wait([failed, started]);
    expect(calls, ["start", "close", "seek"]);
    await expectLater(cancelled.send(Uint8List(1)), throwsStateError);
    await live.stop();
    await live.stop();
    expect(calls, ["start", "close", "seek", "close"]);
  });

  test("a failed startup can be retried", () async {
    final failed = expectLater(hub.start(), throwsA(isA<PlatformException>()));
    ready.completeError(PlatformException(code: "failed"));
    await failed;
    ready = Completer<void>()..complete();
    await hub.start();
    expect(calls, ["start", "start"]);
  });

  test("a second hub cannot replace the active handler", () async {
    ready.complete();
    await hub.start();
    final other = NearbyHub();
    await expectLater(other.start(), throwsStateError);
    await other.stop();
    await hub.newLink().start(discover: true);
    expect(calls, ["start", "seek"]);
  });

  test("stopping during startup prevents a late seek", () async {
    final link = hub.newLink();
    final stopped = expectLater(link.start(discover: true), throwsStateError);
    await hub.stop();
    ready.complete();
    await stopped;
    await link.stop();
    expect(calls, ["start", "stop"]);
  });
}
