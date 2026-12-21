// The group protocol over in-memory links: the coordinator routes envelopes
// it cannot read; members advance as envelopes arrive in any order.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:flutter_test/flutter_test.dart';

import 'link_support.dart';
import 'support.dart';

Future<List<GroupKeysHandle>> runGroup(int t, int n,
    {Map<String, Object?>? Function(int member, Map<String, Object?>)?
        tamper}) async {
  final devices = [
    for (var i = 0; i < n; i++) await DeviceKeysHandle.generate()
  ];
  final hubEnds = <GroupLink>[], memberEnds = <GroupLink>[];
  for (var i = 2; i <= n; i++) {
    final (hub, member) =
        MemoryLink.pair(tamperA: tamper == null ? null : (m) => tamper(i, m));
    hubEnds.add(hub);
    memberEnds.add(member);
  }
  final joined = [
    for (var i = 0; i < n - 1; i++)
      joinCeremony(
          device: devices[i + 1], link: memberEnds[i], accept: (_) => true)
  ];
  final hub =
      coordinateCeremony(device: devices[0], threshold: t, links: hubEnds);
  // Waits for everyone; the first failure wins and the others are collected.
  return Future.wait([hub, ...joined], eagerError: true)
      .timeout(const Duration(minutes: 2));
}

void main() {
  setUpAll(loadLibrary);

  for (final (t, n) in [(2, 2), (2, 3), (3, 5)]) {
    test('a $t-of-$n group forms through the coordinator', () async {
      final keys = await runGroup(t, n);
      final infos = keys.map((k) => k.info()).toList();
      expect(infos.map((i) => i.participant).toList(),
          [for (var i = 1; i <= n; i++) i]);
      for (final info in infos) {
        expect(info.groupKey, infos.first.groupKey);
        expect(info.viewKey, infos.first.viewKey);
        expect(info.transcriptHash, infos.first.transcriptHash);
        expect(info.threshold, t);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  test('a coordinator that modifies a forwarded envelope stops the ceremony',
      () async {
    var flipped = false;
    await expectLater(
      runGroup(2, 3, tamper: (member, m) {
        if (!flipped && member == 3 && m['t'] == 'part') {
          flipped = true;
          final d = m['d'] as String;
          // Change one base64 character in the middle of the envelope.
          final i = d.length ~/ 2;
          final c = d[i] == 'A' ? 'B' : 'A';
          return {...m, 'd': d.replaceRange(i, i + 1, c)};
        }
        return m;
      }),
      throwsA(anything),
    );
    expect(flipped, isTrue);
  });

  test('a coordinator that drops an envelope never completes', () async {
    var dropped = false;
    await expectLater(
      runGroup(2, 3, tamper: (member, m) {
        if (!dropped && member == 2 && m['t'] == 'part') {
          dropped = true;
          return null;
        }
        return m;
      }).timeout(const Duration(seconds: 20)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('a coordinator that swaps a member\'s keys in the setup is refused',
      () async {
    final stranger = await DeviceKeysHandle.generate();
    await expectLater(
      runGroup(2, 3, tamper: (member, m) {
        if (member == 2 && m['t'] == 'member' && m['index'] == 2) {
          // Member 2 is told it is someone else: it must refuse.
          return {...m, 'keys': base64Of(stranger.publicKeys())};
        }
        return m;
      }).timeout(const Duration(seconds: 30)),
      throwsA(anything),
    );
  });

  test('a group counts as created only once every member committed', () async {
    final keys = await runGroup(2, 3);
    final hash = keys.first.info().transcriptHash;
    for (final k in keys) {
      // Every member holds every other member's commit.
      expect(k.info().transcriptHash, hash);
    }
    // Another group's member, or a forged signature, is not a commit.
    expect(
        keys.first.verifyCommit(index: 2, signature: Uint8List(64)), isFalse);
    expect(
        keys.first.verifyCommit(index: 1, signature: Uint8List(64)), isFalse);
    expect(groupFingerprint(hash), hasLength(16));
    expect(groupFingerprint(hash).every((v) => v >= 0 && v < 32), isTrue);
  });

  test('no member that obtained its keys loses them when the end fails',
      () async {
    final devices = [
      for (var i = 0; i < 3; i++) await DeviceKeysHandle.generate()
    ];
    bool isCommitPart(Map<String, Object?> m) {
      if (m['t'] != 'part' || m['i'] != 0) return false;
      final bytes = base64.decode(m['d']! as String);
      return bytes.length > 38 && bytes[38] == 7; // MessageKind::CeremonyCommit
    }

    // Member 2 never receives the others' commits (the coordinator drops
    // them); member 3's final report is replaced by an abort. Everything
    // fails right after every member obtained its keys.
    final (hub2, member2) =
        MemoryLink.pair(tamperA: (m) => isCommitPart(m) ? null : m);
    final (member3, hub3) = MemoryLink.pair(
        tamperA: (m) => m['t'] == 'done' ? {'t': 'abort', 'reason': 'x'} : m);
    Future<Object> outcome(Future<GroupKeysHandle> f) => f
        .timeout(const Duration(seconds: 60))
        .then<Object>((k) => k, onError: (Object e) => e);
    final results = await Future.wait([
      outcome(coordinateCeremony(
          device: devices[0], threshold: 2, links: [hub2, hub3])),
      outcome(
          joinCeremony(device: devices[1], link: member2, accept: (_) => true)),
      outcome(
          joinCeremony(device: devices[2], link: member3, accept: (_) => true)),
    ]);
    final held = [
      for (final r in results)
        switch (r) {
          GroupKeysHandle k => k,
          GroupIncompleteException(:final keys) => keys,
          _ => fail('a member lost its keys: $r'),
        }
    ];
    // Member 2 knows it is not confirmed; nobody discarded its share, and
    // everyone holds the same group.
    expect(results[1], isA<GroupIncompleteException>());
    for (final k in held) {
      expect(k.info().transcriptHash, held.first.info().transcriptHash);
    }
  });

  test('a commit that does not verify never counts', () async {
    // Three members exchange envelopes directly; before member 3's real
    // commit reaches member 1, a forged one (signed by member 3's device but
    // over nothing) arrives. Member 1 must refuse it and never count itself
    // committed.
    final g = await Group.create(2, 3);
    final session = Uint8List.fromList(newSessionId());
    final members = <int, CeremonyMember>{};
    final queue = <(int, Uint8List)>[];
    for (final m in g.members) {
      final (member, out) = await CeremonyMember.start(
          device: m.device, roster: g.roster, me: m.index, session: session);
      members[m.index] = member;
      queue.addAll(out.map((o) => (o.recipient, o.envelope)));
    }
    final forged = await seal(
        device: g.members[2].device,
        roster: g.roster,
        session: session,
        kind: Kind.ceremonyCommit,
        sender: 3,
        recipient: 1,
        sequence: 0,
        payload: Uint8List(64));
    var injected = false;
    Object? refused;
    while (queue.isNotEmpty) {
      final (to, envelope) = queue.removeAt(0);
      final header = route(envelope: envelope);
      if (!injected && to == 1 && header.kind == Kind.ceremonyCommit) {
        injected = true;
        try {
          await members[1]!.deliver(forged);
        } catch (e) {
          refused = e;
        }
      }
      if (refused != null && to == 1) {
        // Member 3's real commit would only equivocate with the forged one;
        // everything else (member 2's commit included) still reaches member
        // 1, which must still not count itself committed.
        if (header.sender == 3 && header.kind == Kind.ceremonyCommit) continue;
        try {
          final out = await members[1]!.deliver(envelope);
          queue.addAll(out.map((o) => (o.recipient, o.envelope)));
        } catch (_) {}
        continue;
      }
      final out = await members[to]!.deliver(envelope);
      queue.addAll(out.map((o) => (o.recipient, o.envelope)));
    }
    expect(injected, isTrue);
    expect(refused, isNotNull);
    expect(members[1]!.committed, isFalse);
    expect(members[1]!.keys, isNotNull);
  });

  test(
      'keys are handed out before the commit leaves, and a withheld finish '
      'does not hold a committed member', () async {
    final devices = [
      for (var i = 0; i < 2; i++) await DeviceKeysHandle.generate()
    ];
    final (hub, end) =
        MemoryLink.pair(tamperA: (m) => m['t'] == 'finish' ? null : m);
    GroupKeysHandle? stored;
    final watch = Stopwatch()..start();
    final results = await Future.wait([
      coordinateCeremony(device: devices[0], threshold: 2, links: [hub]),
      joinCeremony(
          device: devices[1],
          link: end,
          accept: (_) => true,
          onKeys: (k) => stored = k,
          finishTimeout: const Duration(seconds: 1)),
    ]).timeout(const Duration(seconds: 30));
    expect(stored, isNotNull);
    expect(results[1].info().transcriptHash, results[0].info().transcriptHash);
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test('an incomplete group is completed later by exchanging commits',
      () async {
    final devices = [
      for (var i = 0; i < 3; i++) await DeviceKeysHandle.generate()
    ];
    bool isCommitPart(Map<String, Object?> m) {
      if (m['t'] != 'part' || m['i'] != 0) return false;
      final bytes = base64.decode(m['d']! as String);
      return bytes.length > 38 && bytes[38] == 7;
    }

    // The coordinator withholds every commit from member 2, and the end
    // fails (member 3's report is turned into an abort): member 2 ends
    // incomplete, member 3 complete.
    final (hub2, member2) =
        MemoryLink.pair(tamperA: (m) => isCommitPart(m) ? null : m);
    final (member3, hub3) = MemoryLink.pair(
        tamperA: (m) => m['t'] == 'done' ? {'t': 'abort', 'reason': 'x'} : m);
    Map<int, Uint8List>? commits3;
    Future<Object> outcome(Future<GroupKeysHandle> f) => f
        .timeout(const Duration(seconds: 60))
        .then<Object>((k) => k, onError: (Object e) => e);
    final results = await Future.wait([
      outcome(coordinateCeremony(
          device: devices[0], threshold: 2, links: [hub2, hub3])),
      outcome(joinCeremony(
          device: devices[1],
          link: member2,
          accept: (_) => true,
          finishTimeout: const Duration(seconds: 2))),
      outcome(joinCeremony(
          device: devices[2],
          link: member3,
          accept: (_) => true,
          onCommitted: (c) => commits3 = c,
          finishTimeout: const Duration(seconds: 2))),
    ]);
    final incomplete = results[1];
    if (incomplete is! GroupIncompleteException) {
      fail('member 2 should be incomplete: $incomplete');
    }
    expect(isGroupComplete(incomplete.keys, incomplete.commits), isFalse);
    final keys3 = results[2] as GroupKeysHandle;
    expect(commits3, isNotNull);

    // Later, members 2 and 3 meet and exchange what they hold.
    final (a, b) = MemoryLink.pair();
    final exchanged = await Future.wait([
      exchangeCommits(
          keys: incomplete.keys,
          device: devices[1],
          link: a,
          held: incomplete.commits),
      exchangeCommits(
          keys: keys3, device: devices[2], link: b, held: commits3!),
    ]);
    expect(isGroupComplete(incomplete.keys, exchanged[0]), isTrue);
    expect(isGroupComplete(keys3, exchanged[1]), isTrue);
  });

  test('forged commits, or another group, are not taken', () async {
    final g = await Group.create(2, 2);
    final keys = await g.runCeremony();
    final hash = keys[0].info().transcriptHash;
    Future<Object> exchangeWith(Map<String, Object?> peer) async {
      final (a, b) = MemoryLink.pair();
      final mine =
          exchangeCommits(keys: keys[0], device: g.members[0].device, link: a)
              .then<Object>((r) => r, onError: (Object e) => e);
      await b.receive();
      await b.send(peer);
      return mine;
    }

    // The right group, but a commit that is not member 2's signature.
    final forged = await exchangeWith({
      't': 'commits',
      'group': base64Of(hash),
      'commits': {'2': base64Of(Uint8List(64))},
    });
    expect(forged, isA<Map<int, Uint8List>>());
    expect((forged as Map).containsKey(2), isFalse);
    // Another group.
    final other = await exchangeWith({
      't': 'commits',
      'group': base64Of(Uint8List(64)),
      'commits': <String, Object?>{},
    });
    expect(other, isA<GroupProtocolException>());
  });

  test('a coordinator trickling messages cannot extend the wait for finish',
      () async {
    final (hub, end) = MemoryLink.pair();
    final watch = Stopwatch()..start();
    final following = followRelay(
        link: end,
        member: _Fixed(Uint8List(32)),
        resultLength: 32,
        finishTimeout: const Duration(seconds: 1));
    expect((await hub.receive())['t'], 'done');
    // A small envelope part every 300 ms, never 'finish'.
    final trickle = Timer.periodic(const Duration(milliseconds: 300), (_) {
      sendEnvelope(hub, Uint8List(10));
    });
    await following.timeout(const Duration(seconds: 10));
    trickle.cancel();
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('members are offered the name the coordinator gave the group', () async {
    final devices = [
      for (var i = 0; i < 2; i++) await DeviceKeysHandle.generate()
    ];
    final (hub, end) = MemoryLink.pair();
    String? offered;
    final results = await Future.wait([
      coordinateCeremony(
          device: devices[0],
          threshold: 2,
          links: [hub],
          name: '  Family\u202e savings\n'),
      joinCeremony(
          device: devices[1],
          link: end,
          accept: (setup) {
            offered = setup.name;
            return true;
          }),
    ]).timeout(const Duration(seconds: 60));
    // Control and direction characters never reach the member.
    expect(offered, 'Family savings');
    // Only a label: the group is the same whatever it is called.
    expect(results[1].info().transcriptHash, results[0].info().transcriptHash);
  });

  test('a group name is cleaned, kept short, and may be absent', () {
    expect(cleanGroupName(' a\tb  c '), 'a b c');
    expect(cleanGroupName('x' * 100)!.length, groupNameMaxLength);
    expect(cleanGroupName('\u2066\n '), isNull);
    expect(cleanGroupName(7), isNull);
  });

  test('a setup with a malformed name is refused', () async {
    final devices = [
      for (var i = 0; i < 2; i++) await DeviceKeysHandle.generate()
    ];
    final (hub, end) = MemoryLink.pair(
        tamperA: (m) => m['t'] == 'setup' ? {...m, 'name': 42} : m);
    final coordinated = coordinateCeremony(
            device: devices[0], threshold: 2, links: [hub])
        .then<Object?>((keys) => keys, onError: (Object error) => error);
    await expectLater(
        joinCeremony(device: devices[1], link: end, accept: (_) => true),
        throwsA(isA<GroupProtocolException>()));
    // The coordinator learns the member left and stops too.
    expect(await coordinated.timeout(const Duration(seconds: 30)),
        isNot(isA<GroupKeysHandle>()));
  });

  test('peer text is shown on one line, short and unparenthesised', () {
    expect(peerText(42), '?');
    final text =
        peerText('x)\nmember 3 sent an invalid commit (proven${'y' * 500}');
    expect(text.contains('\n'), isFalse);
    expect(text.contains(')'), isFalse);
    expect(text.length, lessThanOrEqualTo(163));
  });

  test('a coordinator cannot replay a member into an old session', () async {
    // The member's fresh nonce is part of the session: a coordinator that
    // swaps it (to reuse a session in which the member already signed) is
    // refused before the member signs anything.
    await expectLater(
      runGroup(2, 3, tamper: (member, m) {
        if (member == 2 && m['t'] == 'member' && m['index'] == 2) {
          return {...m, 'nonce': base64Of(Uint8List(32))};
        }
        return m;
      }).timeout(const Duration(seconds: 30)),
      throwsA(isA<GroupProtocolException>().having(
          (e) => e.reason, 'reason', 'this device is not in the roster')),
    );
  });

  test('large envelopes travel in parts and come back intact', () async {
    final (a, b) = MemoryLink.pair();
    final big = randomBytes(10000);
    await sendEnvelope(a, big);
    expect(a.sent, 4);
    final assembler = EnvelopeAssembler();
    Uint8List? out;
    for (var i = 0; i < 4; i++) {
      out = assembler.add(await b.receive());
    }
    expect(out, big);
    // Parts out of order are refused.
    await sendEnvelope(a, big);
    final first = await b.receive(), second = await b.receive();
    final fresh = EnvelopeAssembler();
    expect(() => fresh.add(second), throwsA(isA<GroupProtocolException>()));
    expect(fresh.add(first), isNull);
  });

  group('relay', () {
    final mine = Uint8List.fromList(List.filled(32, 1));
    final other = Uint8List.fromList(List.filled(32, 2));

    Future<(Object?, Object?)> relay(Uint8List local, Uint8List remote) async {
      final (hub, end) = MemoryLink.pair();
      final session = Uint8List(32);
      Future<Object?> outcome(Future<void> f) => f
          .timeout(const Duration(seconds: 10))
          .then<Object?>((_) => null, onError: (Object e) => e);
      final results = await Future.wait([
        outcome(coordinateRelay(
            me: 1,
            session: session,
            links: {2: hub},
            local: _Fixed(local),
            first: const [],
            resultLength: 32)),
        outcome(
            followRelay(link: end, member: _Fixed(remote), resultLength: 32)),
      ]);
      return (results[0], results[1]);
    }

    test('finishes only when every member reports the same result', () async {
      expect(await relay(mine, mine), (null, null));
      final (hub, member) = await relay(mine, other);
      expect((hub! as GroupProtocolException).reason,
          'members reached different results');
      expect((member! as GroupProtocolException).reason,
          startsWith('the coordinator aborted (unverified'));
    });

    test('a member refuses a finish for another result', () async {
      final (hub, end) = MemoryLink.pair();
      final following =
          followRelay(link: end, member: _Fixed(mine), resultLength: 32);
      expect((await hub.receive())['t'], 'done');
      await hub.send({'t': 'finish', 'hash': base64Of(other)});
      await expectLater(
          following,
          throwsA(isA<GroupProtocolException>().having(
              (e) => e.reason, 'reason', 'members reached different results')));
    });

    test(
        'after a failure nothing more leaves, and the relay waits for '
        'the local member', () async {
      final g = await Group.create(2, 3);
      final session = Uint8List.fromList(newSessionId());
      final (hub2, end2) = MemoryLink.pair();
      final (hub3, end3) = MemoryLink.pair();
      // What the local member produces once it is released: say, its share.
      final share = randomBytes(100);
      final local = _Slow([(recipient: 3, envelope: share)]);
      var returned = false;
      final running = coordinateRelay(
              me: 1,
              session: session,
              links: {2: hub2, 3: hub3},
              local: local,
              first: const [],
              resultLength: 32)
          .then<Object?>((_) => null, onError: (Object e) => e)
        ..whenComplete(() => returned = true);
      await sendEnvelope(
          end2,
          await seal(
              device: g.members[1].device,
              roster: g.roster,
              session: session,
              kind: Kind.signingPreprocess,
              sender: 2,
              recipient: 1,
              sequence: 0,
              payload: [1]));
      await local.started.future;
      // Member 3 aborts while the local member is still working.
      await end3.send({'t': 'abort', 'reason': 'gone'});
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(returned, isFalse, reason: 'returned while the member worked');
      local.gate.complete();
      final error = await running;
      expect(local.finished, isTrue);
      expect(error, isA<GroupProtocolException>());
      // Member 3 got the abort and nothing after it.
      expect((await end3.receive())['t'], 'abort');
      final more = await end3
          .receive()
          .timeout(const Duration(milliseconds: 300), onTimeout: () => {});
      expect(more, isEmpty, reason: 'something left after the failure');
    });

    test('an envelope claiming another sender or session is refused', () async {
      final g = await Group.create(2, 3);
      final session = Uint8List.fromList(newSessionId());
      Future<(Object?, int)> forward(
          int sender, Uint8List envelopeSession) async {
        final (hub, end) = MemoryLink.pair();
        final envelope = await seal(
            device: g.members[sender - 1].device,
            roster: g.roster,
            session: envelopeSession,
            kind: Kind.signingPreprocess,
            sender: sender,
            recipient: 1,
            sequence: 0,
            payload: [1, 2, 3]);
        final local = _Fixed(null);
        final running = coordinateRelay(
            me: 1,
            session: session,
            links: {2: hub, 3: MemoryLink.pair().$1},
            local: local,
            first: const [],
            resultLength: 32);
        await sendEnvelope(end, envelope);
        final error = await running
            .timeout(const Duration(seconds: 2))
            .then<Object?>((_) => null, onError: (Object e) => e);
        return (error, local.delivered.length);
      }

      // Member 3's envelope arriving on member 2's link.
      final wrong = isA<GroupProtocolException>()
          .having((e) => e.reason, 'reason', 'envelope from the wrong member');
      var (error, delivered) = await forward(3, session);
      expect(error, wrong);
      expect(delivered, 0);
      // Member 2's own envelope, but for another session.
      (error, delivered) = await forward(2, Uint8List.fromList(newSessionId()));
      expect(error, wrong);
      expect(delivered, 0);
      // The right sender and session reach the local member; the relay then
      // keeps waiting for the members' results.
      (error, delivered) = await forward(2, session);
      expect(error, isA<TimeoutException>());
      expect(delivered, 1);
    });
  });
}

/// A member whose delivery waits for [gate], then answers with [answer].
class _Slow implements RelayMember {
  _Slow(this.answer);

  final List<Outgoing> answer;
  final gate = Completer<void>();
  final started = Completer<void>();
  var finished = false;

  @override
  Uint8List? get result => null;

  @override
  Future<List<Outgoing>> deliver(Uint8List envelope) async {
    started.complete();
    await gate.future;
    finished = true;
    return answer;
  }
}

/// A member whose result is fixed and that only records what it receives.
class _Fixed implements RelayMember {
  _Fixed(this.result);

  @override
  final Uint8List? result;
  final delivered = <Uint8List>[];

  @override
  Future<List<Outgoing>> deliver(Uint8List envelope) async {
    delivered.add(envelope);
    return const [];
  }
}
