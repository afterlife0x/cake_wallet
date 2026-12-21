// Shared helpers for the Dart tests: a simulated group whose members talk
// only through sealed envelopes, as they will in the app.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:monero_multisig/monero_multisig.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the library built on the host (MONERO_MULTISIG_DYLIB).
Future<void> loadLibrary() async {
  final path = Platform.environment['MONERO_MULTISIG_DYLIB'];
  if (path == null) {
    fail('Set MONERO_MULTISIG_DYLIB to the built libmonero_multisig_ffi.dylib');
  }
  await MoneroMultisig.initialize(libraryPath: path);
}

Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
}

Matcher throwsMultisig(ErrorKind kind, {int? participant}) => throwsA(
      isA<MultisigError>().having((e) => e.kind, 'kind', kind).having(
          (e) => e.participant,
          'participant',
          participant == null ? anything : participant),
    );

/// One simulated member: its device, its inbox and its ceremony.
class Member {
  Member(this.index, this.device);
  final int index;
  final DeviceKeysHandle device;
  late InboxHandle inbox;
  late DkgSession session;
}

class Group {
  Group(this.members, this.roster, this.session);
  final List<Member> members;
  final RosterHandle roster;
  final Uint8List session;

  static Future<Group> create(int threshold, int participants) async {
    final devices = [
      for (var i = 0; i < participants; i++) await DeviceKeysHandle.generate()
    ];
    final roster = RosterHandle(
        threshold: threshold,
        members: [for (final d in devices) d.publicKeys()]);
    final members = [
      for (var i = 0; i < participants; i++) Member(i + 1, devices[i])
    ];
    for (final m in members) {
      expect(roster.indexOf(device: m.device), m.index);
    }
    final group = Group(members, roster, Uint8List.fromList(newSessionId()));
    for (final m in members) {
      m.inbox = InboxHandle(session: group.session);
    }
    return group;
  }

  /// Seals `payload` from `from` to `to` and has `to` open it.
  Future<Received> send(Member from, Member to, Kind kind, List<int> payload,
      {int sequence = 0}) async {
    final envelope = await seal(
        device: from.device,
        roster: roster,
        session: session,
        kind: kind,
        sender: from.index,
        recipient: to.index,
        sequence: sequence,
        payload: payload);
    return to.inbox.receive(
        device: to.device, roster: roster, me: to.index, envelope: envelope);
  }

  /// Starts every member and exchanges round 1.
  Future<void> startAndExchangeRound1() async {
    for (final m in members) {
      m.session = await DkgSession.start(
          roster: roster, me: m.index, sessionId: session, device: m.device);
    }
    // Round 1: broadcast commitments.
    final round1 = {for (final m in members) m.index: <IndexedBytes>[]};
    for (final from in members) {
      for (final to in members.where((m) => m != from)) {
        final r = await send(
            from, to, Kind.ceremonyCommitments, from.session.round1());
        expect(r.sender, from.index);
        expect(r.duplicate, isFalse);
        round1[to.index]!.add(IndexedBytes(index: r.sender, bytes: r.payload));
      }
    }
    this.round1 = round1;
  }

  late Map<int, List<IndexedBytes>> round1;

  /// Every member's sealed round-2 envelopes, grouped by recipient.
  Future<Map<int, List<Uint8List>>> round2Envelopes() async {
    final round2 = {for (final m in members) m.index: <Uint8List>[]};
    for (final from in members) {
      final sealed = await from.session.receiveCommitments(
          messages: round1[from.index]!, device: from.device);
      expect(sealed.map((s) => s.index).toSet(),
          members.where((m) => m != from).map((m) => m.index).toSet());
      for (final envelope in sealed) {
        round2[envelope.index]!.add(envelope.bytes);
      }
    }
    return round2;
  }

  Future<List<GroupKeysHandle>> runCeremony() async {
    await startAndExchangeRound1();
    // Round 2: the ceremony returns one sealed envelope per recipient; Dart
    // only carries them.
    final round2 = await round2Envelopes();
    // Confirmations.
    final confirmations = {for (final m in members) m.index: <IndexedBytes>[]};
    for (final from in members) {
      final confirmation = await from.session
          .receiveShares(envelopes: round2[from.index]!, device: from.device);
      expect(confirmation.length, 64);
      for (final to in members.where((m) => m != from)) {
        final r = await send(from, to, Kind.ceremonyConfirmation, confirmation);
        confirmations[to.index]!
            .add(IndexedBytes(index: r.sender, bytes: r.payload));
      }
    }
    return [
      for (final m in members)
        await m.session.complete(confirmations: confirmations[m.index]!)
    ];
  }
}

/// Runs [body], turning a [MultisigError] into a readable failure.
Future<T> step<T>(String name, Future<T> Function() body) async {
  try {
    return await body();
  } on MultisigError catch (e) {
    fail('$name: ${e.kind.name} (participant ${e.participant}): ${e.message}');
  }
}

String base64Of(List<int> bytes) => base64.encode(bytes);
