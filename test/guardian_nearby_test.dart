// Guardian custody over the nearby engine, and the nearby experience on a
// small iPhone screen. Synthetic data; the iOS plugins are mocked.
import 'dart:ui';
import 'dart:async';
import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// The painter and the mark loader are internal to the engine.
// ignore: implementation_imports
import 'package:cake_nearby/src/ui/nearby_art.dart';
// ignore: implementation_imports
import 'package:cake_nearby/src/ui/nearby_painter.dart';
import 'package:guardian_transfer/guardian_transfer.dart';

class _FakeTransport implements NearbyTransport {
  _FakeTransport._();
  late _FakeTransport other;
  final _events = StreamController<NearbyTransportEvent>.broadcast();
  final _incoming = StreamController<Uint8List>.broadcast();
  bool started = false;

  static (_FakeTransport, _FakeTransport) pair() {
    final a = _FakeTransport._(), b = _FakeTransport._();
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

class _Sender implements GuardianNearbySender {
  final calls = <String>[];
  String? receipt;
  @override
  Future<String> createOffer() async {
    calls.add('offer');
    return 'cake-guardian.1.offer.AAAA';
  }

  @override
  Future<String> seal(String reply) async {
    calls.add('seal:$reply');
    return 'cake-guardian.1.deposit-reply.BBBB';
  }

  @override
  Future<void> confirmReceipt(String value) async => receipt = value;

}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> cupcakeCalls;

  setUp(() {
    cupcakeCalls = [];
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      cupcakeCalls.add(call);
      switch (call.method) {
        case 'answerOffer':
          return 'cake-guardian.1.custody-key.CCCC';
        case 'accept':
          return 'cake-guardian.1.receipt.DDDD';
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(GuardianTransfer.channel, null));

  Future<void> custody(void Function(_FakeTransport, _FakeTransport) touch,
      {bool Function()? matches, required _Sender sender}) async {
    final (cake, cupcake) = _FakeTransport.pair();
    final a = NearbySession(role: NearbyRole.initiator, purpose: guardianCustodyPurpose, transport: cake);
    final b = NearbySession(role: NearbyRole.responder, purpose: guardianCustodyPurpose, transport: cupcake);
    for (final s in [a, b]) {
      s.state.addListener(() {
        if (s.state.value.phase == NearbyPhase.verify) s.answerCode(matches?.call() ?? true);
      });
    }
    final runs = Future.wait([
      a.run((channel) => GuardianNearby.send(channel, sender)),
      b.run((channel) => GuardianNearby.receive(channel, name: 'Alice')),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    touch(cake, cupcake);
    await runs;
  }

  test('a Guardian reaches Cupcake and Cake Wallet verifies its receipt', () async {
    final sender = _Sender();
    await custody((a, b) {
      a.touch();
      b.touch();
    }, sender: sender);
    expect(sender.calls, ['offer', 'seal:cake-guardian.1.custody-key.CCCC']);
    expect(sender.receipt, 'cake-guardian.1.receipt.DDDD');
    final accept = cupcakeCalls.singleWhere((c) => c.method == 'accept');
    expect((accept.arguments as Map)['text'], 'cake-guardian.1.deposit-reply.BBBB');
    expect((accept.arguments as Map)['name'], 'Alice');
    expect(cupcakeCalls.where((c) => c.method == 'setupProgress'), isEmpty);
  });

  test('when Cupcake refuses the Guardian both phones show why, and Cake Wallet keeps it sealed',
      () async {
    messenger.setMockMethodCallHandler(GuardianTransfer.channel, (call) async {
      cupcakeCalls.add(call);
      switch (call.method) {
        case 'answerOffer':
          return 'cake-guardian.1.custody-key.CCCC';
        case 'accept':
          // Cupcake already holds a Guardian of this backup.
          throw PlatformException(code: 'sameBackup', details: 'held-id');
      }
      return null;
    });
    final (cake, cupcake) = _FakeTransport.pair();
    final a = NearbySession(role: NearbyRole.initiator, purpose: guardianCustodyPurpose, transport: cake);
    final b = NearbySession(role: NearbyRole.responder, purpose: guardianCustodyPurpose, transport: cupcake);
    for (final s in [a, b]) {
      s.state.addListener(() {
        if (s.state.value.phase == NearbyPhase.verify) s.answerCode(true);
      });
    }
    final sender = _Sender();
    final results = Future.wait([
      a.run((channel) => GuardianNearby.send(channel, sender)).then<Object?>((_) => null, onError: (Object e) => e),
      b.run((channel) => GuardianNearby.receive(channel, name: 'Alice')).then<Object?>((_) => null, onError: (Object e) => e),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    cake.touch();
    cupcake.touch();
    final [cakeError, cupcakeError] = await results;
    expect(cakeError, isA<NearbyException>().having((e) => e.detail, 'detail', 'peer:sameBackup'));
    expect(cupcakeError, isA<NearbyException>().having((e) => e.detail, 'detail', 'sameBackup'));
    expect(a.state.value.detail, 'peer:sameBackup');
    expect(b.state.value.detail, 'sameBackup');
    // The deposit had left, so the refusal is not trusted: the Guardian stays
    // recorded as sealed to this custodian, with no receipt.
    expect(sender.calls, ['offer', 'seal:cake-guardian.1.custody-key.CCCC']);
    expect(sender.receipt, isNull);
  });

  test('when the codes differ nothing is sealed and Cupcake keeps no pending reply', () async {
    final sender = _Sender();
    await expectLater(
      custody((a, b) {
        a.touch();
        b.touch();
      }, sender: sender, matches: () => false),
      throwsA(isA<NearbyException>()),
    );
    expect(sender.calls, isEmpty, reason: 'pairing failed before the Guardian protocol started');
    expect(cupcakeCalls.where((c) => c.method == 'answerOffer'), isEmpty);
  });

  for (final textScale in [1.0, 1.3])
  testWidgets('the nearby experience renders every phase on an iPhone SE screen (text x$textScale)',
      (tester) async {
    tester.view.physicalSize = const Size(750, 1334);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (cake, cupcake) = _FakeTransport.pair();
    final session = NearbySession(role: NearbyRole.initiator, purpose: guardianCustodyPurpose, transport: cake);
    final other = NearbySession(role: NearbyRole.responder, purpose: guardianCustodyPurpose, transport: cupcake);
    other.state.addListener(() {
      if (other.state.value.phase == NearbyPhase.verify) other.answerCode(true);
    });
    var finished = false;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [guardianLocalizationsDelegate],
      home: Builder(
        builder: (context) => NearbyExperience(
          session: session,
          labels: GuardianNearby.labels(context, sending: true),
          protocol: (channel) => GuardianNearby.send(channel, _Sender()),
          brand: cakeWalletNearbyBrand,
          peerBrand: cupcakeNearbyBrand,
          onFinished: (done) => finished = done,
        ),
      ),
    ));
    unawaited(other.run((channel) => GuardianNearby.receive(channel, name: 'Bob')).then((_) {}, onError: (Object _) {}));
    Future<void> settle(NearbyPhase phase) async {
      for (var i = 0; i < 400 && session.state.value.phase != phase; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(session.state.value.phase, phase);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: '$phase');
    }

    await settle(NearbyPhase.found);
    expect(find.text('Touch the phones together'), findsOneWidget);
    cake.touch();
    cupcake.touch();
    await settle(NearbyPhase.verify);
    expect(find.text('Do both phones show the same symbols?'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(NearbySymbol), findsNWidgets(nearbyCodeLength));
    await tester.tap(find.text('They match'));
    await settle(NearbyPhase.done);
    expect(find.text('Saved in Cupcake'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Done'));
    expect(finished, isTrue);
  });

  testWidgets('the particle choreography paints every step with the real marks', (tester) async {
    final arts = await tester.runAsync(() => Future.wait([
          NearbyArt.load(cakeWalletNearbyBrand),
          NearbyArt.load(cupcakeNearbyBrand),
        ]));
    expect(arts, isNotNull);
    expect(arts![0], isNotNull, reason: 'Cake Wallet mark');
    expect(arts[1], isNotNull, reason: 'Cupcake mark');
    addTearDown(arts[0]!.image.dispose);
    addTearDown(arts[1]!.image.dispose);
    expect(arts[0]!.points, hasLength(NearbyArt.particles * 2));
    final own = NearbyCloud(arts[0], cakeWalletNearbyBrand, 1);
    final peer = NearbyCloud(arts[1], cupcakeNearbyBrand, 2);
    const size = Size(375, 667);
    final steps = <NearbyVisuals>[
      for (final t in [0.0, 1.2, 2.5])
        NearbyVisuals(time: t, lift: 0, failure: 0, edge: 0, beat: 0, reduceMotion: false),
      for (final t in [3.0, 3.6, 4.5])
        NearbyVisuals(time: t, formAt: 2.8, lift: 0, failure: 0, edge: .6, beat: .5, reduceMotion: false),
      const NearbyVisuals(time: 6, formAt: 2, touchAt: 5.8, lift: 0, failure: 0, edge: 1, beat: 0, reduceMotion: false),
      const NearbyVisuals(time: 8, formAt: 2, touchAt: 5.8, lift: 1, failure: 0, edge: 0, beat: 0, reduceMotion: false),
      for (final d in [.3, .9, 1.6])
        NearbyVisuals(time: 10 + d, formAt: 2, touchAt: 5.8, outAt: 10, lift: 0, failure: 0, edge: .8, beat: 0, reduceMotion: false),
      for (final d in [.4, 1.0, 2.0])
        NearbyVisuals(time: 12.1 + d, formAt: 2, touchAt: 5.8, outAt: 10, inAt: 12.1, lift: 0, failure: 0, edge: .4, beat: 0, reduceMotion: false),
      const NearbyVisuals(time: 11, formAt: 2, touchAt: 5.8, outAt: 10, lift: 0, failure: 1, edge: 0, beat: 0, reduceMotion: false),
      const NearbyVisuals(time: 12.5, formAt: 2, outAt: 10, inAt: 12.1, lift: 0, failure: 0, edge: 0, beat: 0, reduceMotion: true),
    ];
    for (final visuals in steps) {
      final recorder = PictureRecorder();
      NearbyPainter(
        visuals: () => visuals,
        brand: cakeWalletNearbyBrand,
        own: own,
        peer: peer,
        repaint: ValueNotifier(0),
      ).paint(Canvas(recorder), size);
      recorder.endRecording().dispose();
    }
  });
}
