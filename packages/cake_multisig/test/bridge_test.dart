// Runs the Rust core through the generated bindings on the host.
//
//   MONERO_MULTISIG_DYLIB=<path to libmonero_multisig_ffi.dylib> flutter test
//
// Every value here crosses the FFI boundary exactly as it will in the app.

import 'dart:async';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadLibrary);

  test(
    'wipe waits for a pending unlock and failed requests release the queue',
    () async {
      const channel = MethodChannel('cake_multisig/keystore');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final started = Completer<void>();
      final release = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'unlock') {
          started.complete();
          await release.future;
          throw PlatformException(code: 'locked');
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final refused = expectLater(
        MultisigKeystore.unlock('Test'),
        throwsA(
          isA<KeystoreException>().having(
            (e) => e.failure,
            'failure',
            KeystoreFailure.locked,
          ),
        ),
      );
      await started.future;
      final wipe = MultisigKeystore.wipe();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['unlock']);
      release.complete();
      await refused;
      await wipe;
      expect(calls, ['unlock', 'wipe']);
    },
  );

  test('a 2-of-3 group is created over sealed envelopes', () async {
    final group = await Group.create(2, 3);
    final keys = await group.runCeremony();
    final infos = keys.map((k) => k.info()).toList();
    for (final info in infos) {
      expect(info.threshold, 2);
      expect(info.participants, 3);
      expect(info.groupKey, infos.first.groupKey);
      expect(info.viewKey, infos.first.viewKey);
      expect(info.transcriptHash, infos.first.transcriptHash);
      expect(info.groupKey.length, 32);
      expect(info.transcriptHash.length, 64);
    }
    expect(infos.map((i) => i.participant).toList(), [1, 2, 3]);
    // Completing consumes the ceremony state.
    for (final m in group.members) {
      expect(() => m.session.transcriptHash(),
          throwsMultisig(ErrorKind.wrongState));
    }
    // The roster comes back from the keys.
    final roster = keys.first.roster();
    for (final m in group.members) {
      expect(roster.indexOf(device: m.device), m.index);
      expect(roster.fingerprint(index: m.index), m.device.fingerprint());
    }
  });

  test('a 3-of-5 group is created over sealed envelopes', () async {
    final group = await Group.create(3, 5);
    final keys = await group.runCeremony();
    expect(keys.map((k) => k.info().groupKey.toString()).toSet().length, 1);
  });

  test('sealed keys open with their key only', () async {
    final group = await Group.create(2, 3);
    final keys = await group.runCeremony();
    final wrapping = WrappingKeyHandle(key: randomBytes(32));

    final record = await sealGroupKeys(key: wrapping, keys: keys[1]);
    final restored = await openGroupKeys(key: wrapping, record: record);
    final a = restored.info(), b = keys[1].info();
    expect(a.participant, b.participant);
    expect(a.groupKey, b.groupKey);
    expect(a.viewKey, b.viewKey);
    expect(a.transcriptHash, b.transcriptHash);

    final device = group.members[0].device;
    final deviceRecord = await sealDeviceKeys(key: wrapping, device: device);
    final restoredDevice =
        await openDeviceKeys(key: wrapping, record: deviceRecord);
    expect(restoredDevice.publicKeys(), device.publicKeys());

    final other = WrappingKeyHandle(key: randomBytes(32));
    await expectLater(openGroupKeys(key: other, record: record),
        throwsMultisig(ErrorKind.storage));
    // A device record is not a group record.
    await expectLater(openGroupKeys(key: wrapping, record: deviceRecord),
        throwsMultisig(ErrorKind.storage));
    final tampered = Uint8List.fromList(record)..[record.length - 1] ^= 1;
    await expectLater(openGroupKeys(key: wrapping, record: tampered),
        throwsMultisig(ErrorKind.storage));
    expect(() => WrappingKeyHandle(key: randomBytes(31)),
        throwsMultisig(ErrorKind.badInput));
  });

  test('a restored device still opens envelopes sealed to the original',
      () async {
    final group = await Group.create(2, 3);
    final wrapping = WrappingKeyHandle(key: randomBytes(32));
    final [one, two, _] = group.members;
    final restored = await openDeviceKeys(
        key: wrapping,
        record: await sealDeviceKeys(key: wrapping, device: two.device));
    final envelope = await seal(
        device: one.device,
        roster: group.roster,
        session: group.session,
        kind: Kind.signingProposal,
        sender: 1,
        recipient: 2,
        sequence: 0,
        payload: [1, 2, 3]);
    final r = await two.inbox.receive(
        device: restored, roster: group.roster, me: 2, envelope: envelope);
    expect(r.payload, [1, 2, 3]);
  });

  test('replays are duplicates; a different message is equivocation', () async {
    final group = await Group.create(2, 3);
    final [one, two, _] = group.members;
    final envelope = await seal(
        device: two.device,
        roster: group.roster,
        session: group.session,
        kind: Kind.ceremonyCommitments,
        sender: 2,
        recipient: 1,
        sequence: 0,
        payload: [1]);
    final first = await one.inbox.receive(
        device: one.device, roster: group.roster, me: 1, envelope: envelope);
    expect(first.duplicate, isFalse);
    final again = await one.inbox.receive(
        device: one.device, roster: group.roster, me: 1, envelope: envelope);
    expect(again.duplicate, isTrue);

    try {
      await group.send(two, one, Kind.ceremonyCommitments, [2]);
      fail('equivocation was accepted');
    } on MultisigError catch (e) {
      expect(e.kind, ErrorKind.equivocation);
      expect(e.participant, 2);
      expect(e.detail, isNotNull);
      // u32 length of the first statement, then both statements.
      final detail = e.detail!;
      final firstLength =
          ByteData.sublistView(detail, 0, 4).getUint32(0, Endian.little);
      expect(firstLength, greaterThan(0));
      expect(detail.length, greaterThan(4 + firstLength));
    }
  });

  test('envelopes for someone else, or another session, are refused', () async {
    final group = await Group.create(2, 3);
    final [one, two, three] = group.members;
    final toTwo = await seal(
        device: one.device,
        roster: group.roster,
        session: group.session,
        kind: Kind.signingProposal,
        sender: 1,
        recipient: 2,
        sequence: 0,
        payload: [9]);
    await expectLater(
        three.inbox.receive(
            device: three.device, roster: group.roster, me: 3, envelope: toTwo),
        throwsMultisig(ErrorKind.envelope));
    // The text names nobody either: the header's indexes are not
    // authenticated (a relay could make it name an honest member).
    try {
      await three.inbox.receive(
          device: three.device, roster: group.roster, me: 3, envelope: toTwo);
    } on MultisigError catch (e) {
      expect(e.message, isNot(matches(RegExp(r'\d'))));
    }
    final otherInbox = InboxHandle(session: randomBytes(32));
    await expectLater(
        otherInbox.receive(
            device: two.device, roster: group.roster, me: 2, envelope: toTwo),
        throwsMultisig(ErrorKind.envelope));
    final tampered = Uint8List.fromList(toTwo)..[toTwo.length - 1] ^= 1;
    await expectLater(
        two.inbox.receive(
            device: two.device,
            roster: group.roster,
            me: 2,
            envelope: tampered),
        throwsMultisig(ErrorKind.envelope));
  });

  test('steps out of order, and after a failure, are refused', () async {
    final group = await Group.create(2, 3);
    final m = group.members.first;
    m.session = await DkgSession.start(
        roster: group.roster,
        me: 1,
        sessionId: group.session,
        device: m.device);
    await expectLater(m.session.receiveShares(envelopes: [], device: m.device),
        throwsMultisig(ErrorKind.wrongState));
    // That refusal did not consume the ceremony...
    // ...but a failure inside a step does: missing messages fail, and then
    // the ceremony is gone.
    await expectLater(
        m.session.receiveCommitments(messages: [], device: m.device),
        throwsMultisig(ErrorKind.participant));
    await expectLater(
        m.session.receiveCommitments(messages: [], device: m.device),
        throwsMultisig(ErrorKind.wrongState));
  });

  test('malformed input is refused', () async {
    final group = await Group.create(2, 3);
    final keys = group.members.map((m) => m.device.publicKeys()).toList();
    expect(() => RosterHandle(threshold: 1, members: keys),
        throwsMultisig(ErrorKind.badInput));
    expect(
        () => RosterHandle(threshold: 2, members: [keys[0], keys[0], keys[1]]),
        throwsMultisig(ErrorKind.badInput));
    expect(
        () => RosterHandle(threshold: 2, members: [
              keys[0],
              keys[1],
              Uint8List.fromList([1, 2])
            ]),
        throwsMultisig(ErrorKind.badInput));
    expect(() => InboxHandle(session: [1, 2, 3]),
        throwsMultisig(ErrorKind.badInput));
    final m = group.members.first;
    m.session = await DkgSession.start(
        roster: group.roster,
        me: 1,
        sessionId: group.session,
        device: m.device);
    final twice = IndexedBytes(index: 2, bytes: Uint8List(1));
    await expectLater(
        m.session
            .receiveCommitments(messages: [twice, twice], device: m.device),
        throwsMultisig(ErrorKind.badInput));
    await expectLater(
        DkgSession.start(
            roster: group.roster,
            me: 2,
            sessionId: group.session,
            device: m.device),
        throwsMultisig(ErrorKind.badInput));
  });

  test('ceremony shares never reach Dart in the clear', () async {
    final group = await Group.create(2, 3);
    await group.startAndExchangeRound1();
    final round2 = await group.round2Envelopes();
    final [one, two, _] = group.members;
    // Dart can neither seal a share nor open one.
    await expectLater(
        seal(
            device: two.device,
            roster: group.roster,
            session: group.session,
            kind: Kind.ceremonyShare,
            sender: 2,
            recipient: 1,
            sequence: 0,
            payload: [1]),
        throwsMultisig(ErrorKind.badInput));
    await expectLater(
        one.inbox.receive(
            device: one.device,
            roster: group.roster,
            me: 1,
            envelope: round2[1]!.first),
        throwsMultisig(ErrorKind.badInput));
  });

  test('a bad round-2 envelope is refused without losing the ceremony',
      () async {
    final group = await Group.create(2, 3);
    await group.startAndExchangeRound1();
    final round2 = await group.round2Envelopes();
    final one = group.members.first;
    final good = round2[1]!;
    final tampered = Uint8List.fromList(good.first)
      ..[good.first.length - 1] ^= 1;
    try {
      await one.session
          .receiveShares(envelopes: [tampered, good[1]], device: one.device);
      fail('a tampered share was accepted');
    } on MultisigError catch (e) {
      expect(e.kind, ErrorKind.envelope);
      // An envelope that does not open proves nothing about its sender.
      expect(e.participant, isNull);
    }
    // Someone else's share is refused too.
    await expectLater(
        one.session.receiveShares(
            envelopes: [round2[2]!.first, good[1]], device: one.device),
        throwsMultisig(ErrorKind.envelope));
    // An identical copy is harmless, and the ceremony goes on.
    final confirmation = await one.session.receiveShares(
        envelopes: [good[0], good[1], good[0]], device: one.device);
    expect(confirmation.length, 64);
  });

  test('two different shares from one member are proven equivocation',
      () async {
    final group = await Group.create(2, 3);
    await group.startAndExchangeRound1();
    final round2 = await group.round2Envelopes();
    final [one, two, _] = group.members;
    // Member 2 runs a second ceremony in the same session, with fresh
    // randomness, and sends member 1 a second, different share.
    final twin = await DkgSession.start(
        roster: group.roster,
        me: 2,
        sessionId: group.session,
        device: two.device);
    final twinRound1 = [
      for (final r in group.round1[2]!)
        r.index == 2 ? IndexedBytes(index: 2, bytes: twin.round1()) : r
    ];
    final twinShares =
        await twin.receiveCommitments(messages: twinRound1, device: two.device);
    final second = twinShares.firstWhere((s) => s.index == 1).bytes;
    expect(round2[1]!, isNot(contains(second)));
    try {
      await one.session.receiveShares(
          envelopes: [...round2[1]!, second], device: one.device);
      fail('equivocation was accepted');
    } on MultisigError catch (e) {
      expect(e.kind, ErrorKind.equivocation);
      expect(e.participant, 2);
      // Shares carry view-key contributions in the clear: the evidence
      // stays in Rust, only the culprit is named.
      expect(e.detail, isNull);
    }
  });

  test('a malformed confirmation names its sender', () async {
    final group = await Group.create(2, 3);
    await group.startAndExchangeRound1();
    final round2 = await group.round2Envelopes();
    final one = group.members.first;
    await one.session.receiveShares(envelopes: round2[1]!, device: one.device);
    await expectLater(
        one.session.complete(confirmations: [
          IndexedBytes(index: 2, bytes: Uint8List(64)),
          IndexedBytes(index: 3, bytes: Uint8List(63)),
        ]),
        throwsMultisig(ErrorKind.participant, participant: 3));
  });

  test('a confirmation that does not verify blames nobody', () async {
    // It only shows that two views differ: whoever caused that (a member
    // that equivocated in round 1, or a relay), it may not be the member
    // whose confirmation was checked.
    final group = await Group.create(2, 3);
    await group.startAndExchangeRound1();
    final round2 = await group.round2Envelopes();
    final one = group.members.first;
    final good = await one.session
        .receiveShares(envelopes: round2[1]!, device: one.device);
    expect(good, hasLength(64));
    await expectLater(
        one.session.complete(confirmations: [
          IndexedBytes(index: 2, bytes: Uint8List(64)),
          IndexedBytes(index: 3, bytes: Uint8List(64)),
        ]),
        throwsA(isA<MultisigError>()
            .having((e) => e.kind, 'kind', ErrorKind.inconsistent)
            .having((e) => e.participant, 'participant', null)
            // Not even the text names anyone.
            .having((e) => e.message, 'message',
                'members saw different data; nobody is proven at fault')));
  });
}
