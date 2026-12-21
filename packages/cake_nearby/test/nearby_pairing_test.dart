// Security tests for the cake_nearby engine: pairing, verified channel and
// session gating. Synthetic data only.
import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:cake_nearby/cake_nearby.dart";
import "package:flutter_test/flutter_test.dart";

class _Link implements NearbyChannel {
  _Link(this.incoming, this._out);
  @override
  final Stream<Uint8List> incoming;
  final StreamController<Uint8List> _out;
  Uint8List? Function(Uint8List)? tap;
  Future<void> Function(Uint8List)? delay;
  final sent = <Uint8List>[];
  @override
  Future<void> send(Uint8List message) async {
    await delay?.call(message);
    sent.add(message);
    final value = tap == null ? message : tap!(message);
    if (value != null && !_out.isClosed) _out.add(value);
  }
}

(_Link, _Link) _pair() {
  final a = StreamController<Uint8List>();
  final b = StreamController<Uint8List>();
  return (_Link(a.stream, b), _Link(b.stream, a));
}

Map<String, Object?> _json(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
Uint8List _bytes(Map<String, Object?> value) => Uint8List.fromList(utf8.encode(jsonEncode(value)));

Matcher _fails(NearbyFailure failure) =>
    throwsA(isA<NearbyException>().having((e) => e.failure, "failure", failure));

Future<(NearbyVerifiedChannel, NearbyVerifiedChannel, List<int>, List<int>)> _paired(
  _Link initiator,
  _Link responder, {
  String purpose = "test/1",
  String? responderPurpose,
}) async {
  List<int>? a;
  List<int>? b;
  final results = await Future.wait([
    NearbyPairing.pair(
      channel: initiator,
      role: NearbyRole.initiator,
      purpose: purpose,
      confirm: (code) async {
        a = code;
        return true;
      },
    ),
    NearbyPairing.pair(
      channel: responder,
      role: NearbyRole.responder,
      purpose: responderPurpose ?? purpose,
      confirm: (code) async {
        b = code;
        return true;
      },
    ),
  ]);
  return (results[0], results[1], a!, b!);
}

void main() {
  // Sessions play haptics through the plugin channel, which needs a binding;
  // with no plugin registered they stay silent.
  TestWidgetsFlutterBinding.ensureInitialized();

  test("pairing shows the same code on both devices and opens an encrypted channel", () async {
    final (i, r) = _pair();
    final (sender, receiver, codeA, codeB) = await _paired(i, r);
    expect(codeA, codeB);
    expect(codeA, hasLength(nearbyCodeLength));
    await sender.send({"t": "hello", "secret": "guardian"});
    expect((await receiver.receive("hello"))["secret"], "guardian");
    await receiver.send({"t": "back"});
    expect((await sender.receive())["t"], "back");
    // Nothing readable crosses the link after pairing.
    final frames = i.sent.map(utf8.decode).where((m) => m.contains('"box"')).toList();
    expect(frames, isNotEmpty);
    expect(frames.any((f) => f.contains("guardian")), isFalse);
  });

  test("a man in the middle cannot make both codes match", () async {
    final (initiator, attackerAsResponder) = _pair();
    final (attackerAsInitiator, responder) = _pair();
    final shown = <List<int>>[];
    final decisions = Completer<void>();
    Future<bool> user(List<int> code) async {
      shown.add(code);
      if (shown.length == 2) decisions.complete();
      await decisions.future;
      return shown[0].toString() == shown[1].toString();
    }

    final results = await Future.wait([
      NearbyPairing.pair(
              channel: initiator, role: NearbyRole.initiator, purpose: "p", confirm: user)
          .then((_) => true, onError: (_) => false),
      NearbyPairing.pair(
              channel: responder, role: NearbyRole.responder, purpose: "p", confirm: user)
          .then((_) => true, onError: (_) => false),
      NearbyPairing.pair(
        channel: attackerAsResponder,
        role: NearbyRole.responder,
        purpose: "p",
        confirm: (_) async => true,
      ).then((_) => true, onError: (_) => false),
      NearbyPairing.pair(
        channel: attackerAsInitiator,
        role: NearbyRole.initiator,
        purpose: "p",
        confirm: (_) async => true,
      ).then((_) => true, onError: (_) => false),
    ]);
    expect(shown[0], isNot(shown[1]));
    expect(results[0], isFalse, reason: "the real initiator must not open a channel");
    expect(results[1], isFalse, reason: "the real responder must not open a channel");
  });

  test("a responder key swapped after its commitment is rejected", () async {
    final (i, r) = _pair();
    r.tap = (bytes) {
      final message = _json(bytes);
      if (message["t"] != "reveal") return bytes;
      message["k"] = base64.encode(List.filled(32, 9));
      return _bytes(message);
    };
    var asked = false;
    final initiator = NearbyPairing.pair(
      channel: i,
      role: NearbyRole.initiator,
      purpose: "p",
      confirm: (_) async => asked = true,
    );
    unawaited(
      NearbyPairing.pair(
        channel: r,
        role: NearbyRole.responder,
        purpose: "p",
        confirm: (_) async => true,
      ).then((_) {}, onError: (Object _) {}),
    );
    await expectLater(initiator, _fails(NearbyFailure.tampered));
    expect(asked, isFalse, reason: "the user is never shown a code for a tampered exchange");
  });

  test("a session paired for another purpose is refused", () async {
    final (i, r) = _pair();
    await expectLater(
      _paired(i, r, purpose: "cake.payment/1", responderPurpose: "cake.guardian.custody/1"),
      throwsA(isA<NearbyException>()),
    );
  });

  test("declining the code opens no channel on either side", () async {
    final (i, r) = _pair();
    final results = await Future.wait([
      NearbyPairing.pair(
              channel: i, role: NearbyRole.initiator, purpose: "p", confirm: (_) async => true)
          .then<NearbyFailure?>((_) => null, onError: (Object e) => (e as NearbyException).failure),
      NearbyPairing.pair(
              channel: r, role: NearbyRole.responder, purpose: "p", confirm: (_) async => false)
          .then<NearbyFailure?>((_) => null, onError: (Object e) => (e as NearbyException).failure),
    ]);
    expect(results[1], NearbyFailure.mismatch);
    expect(results[0], isNotNull);
  });

  test("overlapping reads complete in request order", () async {
    final (i, r) = _pair();
    final (sender, receiver, _, _) = await _paired(i, r);
    final reads = Future.wait([receiver.receive("one"), receiver.receive("two")]);
    await sender.send({"t": "one"});
    await sender.send({"t": "two"});
    final messages = await reads.timeout(const Duration(seconds: 2));
    expect(messages.map((message) => message["t"]), ["one", "two"]);
  });

  test("cancellation completes every pending read", () async {
    final (i, r) = _pair();
    final (_, receiver, _, _) = await _paired(i, r);
    final checks = List.generate(
      3,
      (_) => expectLater(
        receiver.receive(),
        _fails(NearbyFailure.cancelled),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await receiver.close();
    await Future.wait(checks).timeout(const Duration(seconds: 2));
  });

  test("queued sends snapshot nested values at call time", () async {
    final (i, r) = _pair();
    final (sender, receiver, _, _) = await _paired(i, r);
    final values = [1];
    final sent = sender.send({"t": "sample", "values": values});
    values[0] = 2;
    await sent;
    expect((await receiver.receive("sample"))["values"], [1]);
  });

  test("overlapping sends leave in order with distinct nonces", () async {
    final (i, r) = _pair();
    final (sender, receiver, _, _) = await _paired(i, r);
    final before = i.sent.length;
    var held = false;
    // Hold back the first encrypted frame so the second send would overtake it
    // if sends were not serialized.
    i.delay = (bytes) async {
      if (!held && _json(bytes)["t"] == "box") {
        held = true;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    };
    await Future.wait([
      sender.send({"t": "one"}),
      sender.send({"t": "two"})
    ]);
    expect((await receiver.receive())["t"], "one");
    expect((await receiver.receive())["t"], "two");
    final counters =
        i.sent.skip(before).map(_json).where((m) => m["t"] == "box").map((m) => m["n"] as int);
    expect(counters, hasLength(2));
    expect(counters.last, counters.first + 1);
  });

  test("modified, replayed and reordered frames are rejected", () async {
    for (final attack in ["flip", "replay", "skip"]) {
      final (i, r) = _pair();
      final (sender, receiver, _, _) = await _paired(i, r);
      Uint8List? first;
      i.tap = (bytes) {
        final message = _json(bytes);
        if (message["t"] != "box") return bytes;
        if (attack == "flip") {
          final data = base64.decode(message["d"]! as String)..[0] ^= 1;
          message["d"] = base64.encode(data);
          return _bytes(message);
        }
        if (attack == "replay") {
          first ??= bytes;
          return first;
        }
        message["n"] = (message["n"]! as int) + 1;
        return _bytes(message);
      };
      await sender.send({"t": "one"});
      if (attack == "replay") {
        expect((await receiver.receive())["t"], "one");
        await sender.send({"t": "two"});
      }
      await expectLater(receiver.receive(), _fails(NearbyFailure.tampered), reason: attack);
    }
  });

  group("session", () {
    test("runs the protocol only after both phones are touched together", () async {
      final (aTransport, bTransport) = _FakeTransport.pair();
      final a = NearbySession(role: NearbyRole.initiator, purpose: "p", transport: aTransport);
      final b = NearbySession(role: NearbyRole.responder, purpose: "p", transport: bTransport);
      for (final s in [a, b]) {
        s.state.addListener(() {
          if (s.state.value.phase == NearbyPhase.verify) s.answerCode(true);
        });
      }
      final received = Completer<String>();
      final runs = Future.wait([
        a.run((channel) => channel.send({"t": "payload", "v": "ok"})),
        b.run((channel) async =>
            received.complete((await channel.receive("payload"))["v"] as String)),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(a.state.value.phase, NearbyPhase.found);
      aTransport.touch();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(a.state.value.phase, NearbyPhase.found, reason: "one touch is not enough");
      bTransport.touch();
      await runs;
      expect(await received.future, "ok");
      expect(a.state.value.phase, NearbyPhase.done);
      expect(b.state.value.phase, NearbyPhase.done);
    });

    test("touches too far apart in time do not start the session", () async {
      final (aTransport, bTransport) = _FakeTransport.pair();
      final a = NearbySession(
        role: NearbyRole.initiator,
        purpose: "p",
        transport: aTransport,
        touchWindow: const Duration(milliseconds: 100),
        timeout: const Duration(milliseconds: 600),
      );
      final b = NearbySession(
        role: NearbyRole.responder,
        purpose: "p",
        transport: bTransport,
        touchWindow: const Duration(milliseconds: 100),
        timeout: const Duration(milliseconds: 600),
      );
      final runs = [a.run((_) async {}), b.run((_) async {})];
      await Future<void>.delayed(const Duration(milliseconds: 20));
      aTransport.touch();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      bTransport.touch();
      await expectLater(runs[0], _fails(NearbyFailure.timeout));
      await expectLater(runs[1], throwsA(isA<NearbyException>()));
      expect(a.state.value.phase, NearbyPhase.failed);
    });

    test("a phone moved long before the other connects without touching does not start", () async {
      final (aTransport, bTransport) = _FakeTransport.pair();
      NearbySession session(NearbyRole role, _FakeTransport transport) => NearbySession(
            role: role,
            purpose: "p",
            transport: transport,
            touchWindow: const Duration(milliseconds: 100),
          );
      final a = session(NearbyRole.initiator, aTransport);
      final b = session(NearbyRole.responder, bTransport);
      for (final s in [a, b]) {
        s.state.addListener(() {
          if (s.state.value.phase == NearbyPhase.verify) s.answerCode(true);
        });
      }
      final runs = Future.wait([a.run((_) async {}), b.run((_) async {})]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Phone A is picked up while its user waits; much later B's user
      // chooses to connect without touching.
      aTransport.touch();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      b.touchManually();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        a.state.value.phase,
        NearbyPhase.found,
        reason: "A's user has not confirmed anything since",
      );
      // A's user then touches (or connects): now both have acted.
      aTransport.touch();
      await runs;
      expect(a.state.value.phase, NearbyPhase.done);
      expect(b.state.value.phase, NearbyPhase.done);
    });

    test("connecting without touching on both phones starts the session", () async {
      final (aTransport, bTransport) = _FakeTransport.pair();
      final a = NearbySession(role: NearbyRole.initiator, purpose: "p", transport: aTransport);
      final b = NearbySession(role: NearbyRole.responder, purpose: "p", transport: bTransport);
      for (final s in [a, b]) {
        s.state.addListener(() {
          if (s.state.value.phase == NearbyPhase.verify) s.answerCode(true);
        });
      }
      final runs = Future.wait([a.run((_) async {}), b.run((_) async {})]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      a.touchManually();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(b.state.value.phase, NearbyPhase.found, reason: "one choice is not enough");
      b.touchManually();
      await runs;
      expect(a.state.value.phase, NearbyPhase.done);
      expect(b.state.value.phase, NearbyPhase.done);
    });

    test("cancelling stops the other phone too", () async {
      final (aTransport, bTransport) = _FakeTransport.pair();
      final a = NearbySession(role: NearbyRole.initiator, purpose: "p", transport: aTransport);
      final b = NearbySession(role: NearbyRole.responder, purpose: "p", transport: bTransport);
      final runs = [a.run((_) async {}), b.run((_) async {})];
      await Future<void>.delayed(const Duration(milliseconds: 20));
      aTransport.touch();
      bTransport.touch();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await a.cancel();
      await expectLater(runs[0], _fails(NearbyFailure.cancelled));
      await expectLater(runs[1], _fails(NearbyFailure.cancelled));
    });
  });
}

class _FakeTransport implements NearbyTransport {
  _FakeTransport._();
  late _FakeTransport other;
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();
  bool started = false;

  static (_FakeTransport, _FakeTransport) pair() {
    final a = _FakeTransport._();
    final b = _FakeTransport._();
    a.other = b;
    b.other = a;
    return (a, b);
  }

  void touch() => _events.add(NearbyTransportEvent.touched);

  @override
  Stream<NearbyTransportEvent> get events => _events.stream;
  @override
  Stream<Uint8List> get incoming => _incoming.stream;

  @override
  Future<void> start({required bool discover}) async {
    started = true;
    if (other.started) {
      Timer.run(() {
        _events.add(NearbyTransportEvent.connected);
        other._events.add(NearbyTransportEvent.connected);
      });
    }
  }

  @override
  Future<void> send(Uint8List message) async => Timer.run(() => other._incoming.add(message));

  @override
  Future<void> stop() async {}
}
