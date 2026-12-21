import 'dart:async';
import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'package:monero_multisig/advanced.dart';

/// The `cake_nearby` purpose of a group creation. A device waiting for this
/// purpose refuses any other, such as a Guardian transfer.
const ceremonyPurpose = 'cake.multisig.ceremony/1';

/// The `cake_nearby` purpose of exchanging commits to complete a group.
const commitsPurpose = 'cake.multisig.commits/1';

/// The `cake_nearby` purpose of signing a proposal.
const signingPurpose = 'cake.multisig.signing/1';

/// How long a nearby session may stay open: the first member's session lasts
/// while the others join one by one and the ceremony runs.
const groupSessionTimeout = Duration(minutes: 10);

/// A [GroupLink] over a `cake_nearby` verified channel.
///
/// `finish` is the last message of a group protocol, and the member closes
/// its link as soon as it has it. Around it, the nearby session is told that
/// the other side closing is the normal end ([NearbySession.expectClose]), so
/// a successful protocol does not end as a disconnection on either side.
class NearbyGroupLink implements GroupLink {
  NearbyGroupLink(this.channel, [this.session]);

  final NearbyVerifiedChannel channel;
  final NearbySession? session;

  @override
  Future<void> send(Map<String, Object?> message) {
    if (message['t'] == 'finish') session?.expectClose();
    return channel.send(message);
  }

  @override
  Future<Map<String, Object?>> receive() async {
    final message = await channel.receive();
    if (message['t'] == 'finish') session?.expectClose();
    return message;
  }
}

/// Links this device, as the coordinator, to [count] other devices one at a
/// time through [hub], then runs [body] over the links. [onSession] receives
/// each link's nearby session (1, 2, ...) so the UI can show its touch and
/// code. Every session stays open until [body] ends, and then until
/// [afterBody] does: an error from it ends this device's sessions as failed.
Future<T> _coordinateNearby<T>({
  required int count,
  required String purpose,
  required void Function(int link, NearbySession session) onSession,
  required NearbyHub? hub,
  required NearbyTransport Function()? transports,
  required Future<T> Function(List<GroupLink> links) body,
  Future<void> Function(T result)? afterBody,
}) async {
  if (count < 1) throw ArgumentError.value(count, 'count');
  final nearby = transports == null ? (hub ?? NearbyHub()) : null;
  // Completes when [body] ends; with its error if it failed, so every
  // member's session ends as failed rather than done.
  final ended = Completer<void>();
  ended.future.ignore();
  final sessions = <Future<void>>[];
  final links = <GroupLink>[];
  try {
    for (var i = 1; i <= count; i++) {
      final session = NearbySession(
        role: NearbyRole.initiator,
        purpose: purpose,
        transport: transports?.call() ?? nearby!.newLink(),
        timeout: groupSessionTimeout,
      );
      onSession(i, session);
      final linked = Completer<GroupLink>();
      final run = session.run((channel) async {
        linked.complete(NearbyGroupLink(channel, session));
        await ended.future;
      });
      sessions.add(run.catchError((Object _) {}));
      links.add(await Future.any([
        linked.future,
        run.then<GroupLink>(
            (_) => throw const GroupProtocolException('member left')),
      ]));
    }
    final result = await body(links);
    if (afterBody != null) await afterBody(result);
    if (!ended.isCompleted) ended.complete();
    return result;
  } catch (error, stack) {
    if (!ended.isCompleted) ended.completeError(error, stack);
    rethrow;
  } finally {
    if (!ended.isCompleted) ended.complete();
    await Future.wait(sessions);
    if (hub == null) await nearby?.stop();
  }
}

/// Joins a coordinator in person and runs [body] over the link.
Future<T> _joinNearby<T>({
  required String purpose,
  required void Function(NearbySession session) onSession,
  required NearbyTransport? transport,
  required Future<T> Function(GroupLink link) body,
  NearbyRole role = NearbyRole.responder,
}) async {
  final session = NearbySession(
    role: role,
    purpose: purpose,
    transport: transport,
    timeout: groupSessionTimeout,
  );
  onSession(session);
  T? result;
  var done = false;
  Object? failure;
  StackTrace? failureStack;
  try {
    await session.run((channel) async {
      try {
        result = await body(NearbyGroupLink(channel, session));
        done = true;
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
        rethrow;
      }
    });
  } on NearbyException {
    // The protocol finished (the coordinator confirmed every member agreed)
    // and only the link's end was reported late: the result stands.
    if (done) return result as T;
    // The session reports protocol errors as a generic operation failure;
    // the caller gets the real one (a decline, an abort with its reason, or
    // a MultisigError naming a participant). A failure of the nearby link
    // itself stays a NearbyException.
    if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
    rethrow;
  }
  if (!done) throw const GroupProtocolException('no result');
  return result as T;
}

/// Creates a `threshold`-of-`participants` group as its coordinator. The other
/// members join one at a time: [onSession] receives each member's nearby
/// session (participant 2, 3, ...) so the UI can show its touch and code.
/// The ceremony starts once every member is linked, and every session stays
/// open until it ends.
Future<GroupKeysHandle> coordinateNearbyCeremony({
  required DeviceKeysHandle device,
  required int threshold,
  required int participants,
  required void Function(int participant, NearbySession session) onSession,
  String? name,
  FutureOr<void> Function(GroupKeysHandle keys)? onKeys,
  FutureOr<void> Function(Map<int, Uint8List> commits)? onCommitted,
  NearbyHub? hub,
  @visibleForTesting NearbyTransport Function()? transports,
}) async {
  // Checked before anyone pairs, not after every member was linked.
  if (threshold < 2 || threshold > participants || participants > 16) {
    throw ArgumentError('a group is t-of-n with 2 <= t <= n <= 16');
  }
  return _coordinateNearby(
    count: participants - 1,
    purpose: ceremonyPurpose,
    onSession: (link, session) => onSession(link + 1, session),
    hub: hub,
    transports: transports,
    body: (links) => coordinateCeremony(
        device: device,
        threshold: threshold,
        links: links,
        name: name,
        onKeys: onKeys,
        onCommitted: onCommitted),
  );
}

/// Joins a group creation in person. [onSession] receives the nearby session
/// for the UI; [accept] sees the coordinator's proposal (threshold, members)
/// and returns whether the user agrees.
Future<GroupKeysHandle> joinNearbyCeremony({
  required DeviceKeysHandle device,
  required void Function(NearbySession session) onSession,
  required FutureOr<bool> Function(CeremonySetup setup) accept,
  FutureOr<void> Function(GroupKeysHandle keys)? onKeys,
  FutureOr<void> Function(Map<int, Uint8List> commits)? onCommitted,
  @visibleForTesting NearbyTransport? transport,
}) =>
    _joinNearby(
      purpose: ceremonyPurpose,
      onSession: onSession,
      transport: transport,
      body: (link) => joinCeremony(
          device: device,
          link: link,
          accept: accept,
          onKeys: onKeys,
          onCommitted: onCommitted),
    );

/// Signs [proposal] in person as its proposer. The other signers join one at
/// a time: [onSession] receives each one's nearby session (1, 2, ...) for the
/// UI. Show the proposal's summary to the user before calling this.
///
/// [publish], if given, runs once the transaction is signed, while this
/// device's sessions are still open, so its nearby screen ends with what
/// publishing did. Every signer already has its result by then and ends
/// normally; an error from [publish] (a [NearbyException] with a detail, to
/// show its own reason) ends only this device's sessions as failed, and is
/// thrown from here.
Future<SignedTransaction> coordinateNearbySigning({
  required DeviceKeysHandle device,
  required GroupKeysHandle keys,
  required WalletHandle wallet,
  required Uint8List proposal,
  required Network network,
  required void Function(int link, NearbySession session) onSession,
  Future<void> Function(SignedTransaction signed)? publish,
  SigningPersistence? persistence,
  NearbyHub? hub,
  @visibleForTesting NearbyTransport Function()? transports,
}) async {
  final summary = await summarize(keys: keys, proposal: proposal);
  return _coordinateNearby(
    count: summary.signers.length - 1,
    purpose: signingPurpose,
    onSession: onSession,
    hub: hub,
    transports: transports,
    body: (links) => coordinateSigning(
        persistence: persistence,
        device: device,
        keys: keys,
        wallet: wallet,
        proposal: proposal,
        network: network,
        links: links),
    afterBody: publish,
  );
}

/// Signs in person as a member that joins the proposer. [accept] sees the
/// proposal as this device reconstructs it and returns whether the user
/// approves it; a fee above [maxFee] is refused first.
Future<SignedTransaction> joinNearbySigning({
  required DeviceKeysHandle device,
  required GroupKeysHandle keys,
  required WalletHandle wallet,
  required Network network,
  required BigInt maxFee,
  required void Function(NearbySession session) onSession,
  required FutureOr<bool> Function(SigningRequest request) accept,
  SigningPersistence? persistence,
  @visibleForTesting NearbyTransport? transport,
}) =>
    _joinNearby(
      purpose: signingPurpose,
      onSession: onSession,
      transport: transport,
      body: (link) => joinSigning(
          persistence: persistence,
          device: device,
          keys: keys,
          wallet: wallet,
          link: link,
          network: network,
          maxFee: maxFee,
          accept: accept),
    );

/// Completes an incomplete group in person ([exchangeCommits]): two members
/// meet, one with [NearbyRole.initiator], the other with
/// [NearbyRole.responder], and exchange the commits they hold. Returns every
/// commit this member now holds; check it with [isGroupComplete].
Future<Map<int, Uint8List>> exchangeNearbyCommits({
  required GroupKeysHandle keys,
  required DeviceKeysHandle device,
  required NearbyRole role,
  required void Function(NearbySession session) onSession,
  Map<int, Uint8List> held = const {},
  @visibleForTesting NearbyTransport? transport,
}) =>
    _joinNearby(
      purpose: commitsPurpose,
      role: role,
      onSession: onSession,
      transport: transport,
      body: (link) async {
        final result = await exchangeCommits(
            keys: keys, device: device, link: link, held: held);
        // The exchange is one message each way: both sides may close now.
        (link as NearbyGroupLink).session?.expectClose();
        return result;
      },
    );
