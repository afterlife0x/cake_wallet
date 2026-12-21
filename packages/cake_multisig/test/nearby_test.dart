// Group creation over the real cake_nearby sessions (touch, pairing, codes,
// verified channels) on an in-memory radio: what each user sees and how each
// session ends, on success and on failure.

import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_nearby.dart';
import 'support.dart';

typedef Outcome<T> = ({T? value, Object? error});

Future<Outcome<T>> outcome<T>(Future<T> run) => run
    .timeout(const Duration(seconds: 60))
    .then<Outcome<T>>((v) => (value: v, error: null),
        onError: (Object e) => (value: null, error: e));

/// Runs a `t`-of-`n` creation: the coordinator and `n - 1` members, each over
/// its own radio pair. [accept] and [sameCode] decide for member `i` (2..n).
Future<
        ({
          Outcome<GroupKeysHandle> coordinator,
          List<Outcome<GroupKeysHandle>> members,
          List<FakeUser> coordinatorUsers,
          List<FakeUser> memberUsers,
        })>
    create(int t, int n,
        {bool Function(int member)? accept,
        bool Function(int member)? sameCode}) async {
  final radios = [for (var i = 2; i <= n; i++) FakeRadio.pair()];
  final coordinatorUsers = <FakeUser>[], memberUsers = <FakeUser>[];
  var next = 0;
  final members = [
    for (var i = 2; i <= n; i++)
      outcome(joinNearbyCeremony(
        device: await DeviceKeysHandle.generate(),
        transport: radios[i - 2].$2,
        onSession: (s) =>
            memberUsers.add(FakeUser(s, sameCode: sameCode?.call(i) ?? true)),
        accept: (setup) =>
            (accept?.call(i) ?? true) &&
            setup.threshold == t &&
            setup.members.length == n,
      ))
  ];
  final coordinator = outcome(coordinateNearbyCeremony(
    device: await DeviceKeysHandle.generate(),
    threshold: t,
    participants: n,
    transports: () => radios[next++].$1,
    onSession: (_, s) => coordinatorUsers.add(FakeUser(s)),
  ));
  final results = await Future.wait([coordinator, ...members]);
  return (
    coordinator: results.first,
    members: results.skip(1).toList(),
    coordinatorUsers: coordinatorUsers,
    memberUsers: memberUsers,
  );
}

void main() {
  setUpAll(loadLibrary);

  test('a 2-of-3 group forms over nearby, and every session ends done',
      () async {
    final r = await create(2, 3);
    expect(r.coordinator.error, isNull);
    for (final m in r.members) {
      expect(m.error, isNull);
    }
    final hash = r.coordinator.value!.info().transcriptHash;
    for (final m in r.members) {
      expect(m.value!.info().transcriptHash, hash);
    }
    // Each pair of devices showed the same code.
    for (var i = 0; i < 2; i++) {
      expect(r.coordinatorUsers[i].code, isNotNull);
      expect(r.coordinatorUsers[i].code, r.memberUsers[i].code);
    }
    // Let the last close events arrive, then nobody may be shown a failure.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final u in [...r.coordinatorUsers, ...r.memberUsers]) {
      expect(u.phase, NearbyPhase.done);
    }
  });

  test('a member that declines gets its own reason, and no session ends done',
      () async {
    final r = await create(2, 2, accept: (_) => false);
    expect(
        r.members.single.error,
        isA<GroupProtocolException>()
            .having((e) => e.reason, 'reason', 'declined'));
    expect(
        r.coordinator.error,
        isA<GroupProtocolException>()
            .having((e) => e.reason, 'reason', contains('declined')));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final u in [...r.coordinatorUsers, ...r.memberUsers]) {
      expect(u.phase, NearbyPhase.failed);
    }
  });

  test('different codes stop both devices before anything is exchanged',
      () async {
    final r = await create(2, 2, sameCode: (_) => false);
    expect(r.members.single.error, isA<NearbyException>());
    expect(r.coordinator.error, isNotNull);
    for (final u in [...r.coordinatorUsers, ...r.memberUsers]) {
      expect(u.phase, NearbyPhase.failed);
    }
  });

  test('two members complete their group by exchanging commits in person',
      () async {
    final g = await Group.create(2, 2);
    final keys = await g.runCeremony();
    final (a, b) = FakeRadio.pair();
    final users = <FakeUser>[];
    final results = await Future.wait([
      exchangeNearbyCommits(
          keys: keys[0],
          device: g.members[0].device,
          role: NearbyRole.initiator,
          transport: a,
          onSession: (s) => users.add(FakeUser(s))),
      exchangeNearbyCommits(
          keys: keys[1],
          device: g.members[1].device,
          role: NearbyRole.responder,
          transport: b,
          onSession: (s) => users.add(FakeUser(s))),
    ]).timeout(const Duration(seconds: 30));
    expect(isGroupComplete(keys[0], results[0]), isTrue);
    expect(isGroupComplete(keys[1], results[1]), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final u in users) {
      expect(u.phase, NearbyPhase.done);
    }
  });

  test('impossible parameters are refused before anyone pairs', () async {
    var paired = false;
    for (final (t, n) in [(1, 2), (3, 2), (2, 17)]) {
      await expectLater(
          coordinateNearbyCeremony(
              device: await DeviceKeysHandle.generate(),
              threshold: t,
              participants: n,
              transports: () => throw StateError('paired'),
              onSession: (_, __) => paired = true),
          throwsArgumentError);
    }
    expect(paired, isFalse);
  });

  group('nearby sessions under adverse timing', () {
    /// Two real sessions over one radio pair, each running [a] and [b].
    Future<(Object?, Object?, NearbyPhase, NearbyPhase)> pairUp(
        Future<void> Function(NearbySession s, NearbyVerifiedChannel c) a,
        Future<void> Function(NearbySession s, NearbyVerifiedChannel c)
            b) async {
      final (ra, rb) = FakeRadio.pair();
      final sa = NearbySession(
          role: NearbyRole.initiator, purpose: 'test/1', transport: ra);
      final sb = NearbySession(
          role: NearbyRole.responder, purpose: 'test/1', transport: rb);
      final ua = FakeUser(sa), ub = FakeUser(sb);
      Future<Object?> run(NearbySession s,
              Future<void> Function(NearbySession, NearbyVerifiedChannel) p) =>
          s
              .run((c) => p(s, c))
              .then<Object?>((_) => null, onError: (Object e) => e);
      final results = await Future.wait([run(sa, a), run(sb, b)]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return (results[0], results[1], ua.phase, ub.phase);
    }

    test('what the other device sent before it aborted is still delivered',
        () async {
      final read = <Object?>[];
      Object? last;
      final (_, errorB, _, _) = await pairUp((s, c) async {
        for (var i = 0; i < 3; i++) {
          await c.send({'t': 'm', 'i': i});
        }
        throw StateError('stop'); // the session then sends its abort
      }, (s, c) async {
        // Everything, the abort included, arrives before this reads.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        for (var i = 0; i < 3; i++) {
          read.add((await c.receive())['i']);
        }
        try {
          await c.receive();
        } catch (e) {
          last = e;
          rethrow;
        }
      });
      expect(read, [0, 1, 2]);
      expect(
          last,
          isA<NearbyException>()
              .having((e) => e.failure, 'failure', NearbyFailure.cancelled));
      expect(errorB, isNotNull);
    });

    test('a device that floods frames before the touch is cut off', () async {
      final (ra, rb) = FakeRadio.pair();
      final session = NearbySession(
          role: NearbyRole.responder, purpose: 'test/1', transport: rb);
      // No user here: nobody touches, so nothing reads the frames.
      final run = session
          .run((c) async {})
          .then<Object?>((_) => null, onError: (Object e) => e);
      await ra.start(discover: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      var sent = 0;
      try {
        for (; sent < 20; sent++) {
          await ra.send(Uint8List.fromList('{"t":"x","i":$sent}'.codeUnits));
          await Future<void>.delayed(Duration.zero);
        }
      } on StateError {
        // The other side hung up: the flood was cut off.
      }
      expect(sent, lessThan(20));
      final error = await run.timeout(const Duration(seconds: 10));
      expect(
          error,
          isA<NearbyException>()
              .having((e) => e.failure, 'failure', NearbyFailure.protocol));
    });

    test('a device that floods frames is cut off', () async {
      final (_, errorB, _, _) = await pairUp((s, c) async {
        for (var i = 0; i < 400; i++) {
          await c.send({'t': 'm', 'i': i});
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }, (s, c) async {
        // Reads nothing until everything arrived.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await c.receive();
      });
      expect(errorB, isA<NearbyException>());
    });

    test('a finish read after the other device closed still ends done',
        () async {
      final (errorA, errorB, phaseA, phaseB) = await pairUp((s, c) async {
        await NearbyGroupLink(c, s).send({'t': 'finish'});
      }, (s, c) async {
        // The sender has closed before this reads its last message.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect((await NearbyGroupLink(c, s).receive())['t'], 'finish');
      });
      expect((errorA, errorB), (null, null));
      expect((phaseA, phaseB), (NearbyPhase.done, NearbyPhase.done));
    });

    test('the side that sent finish ends done when the other closes first',
        () async {
      final (errorA, errorB, phaseA, phaseB) = await pairUp((s, c) async {
        await NearbyGroupLink(c, s).send({'t': 'finish'});
        // The receiver closes while this side is still working.
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }, (s, c) async {
        expect((await NearbyGroupLink(c, s).receive())['t'], 'finish');
      });
      expect((errorA, errorB), (null, null));
      expect((phaseA, phaseB), (NearbyPhase.done, NearbyPhase.done));
    });
  });
}
