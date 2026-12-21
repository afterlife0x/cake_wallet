// Signing between phones over links, against the official monerod on a local
// regtest chain: the proposer sends the proposal, every signer rebuilds and
// approves it, preprocesses and shares are relayed, and both signers end
// with the same transaction. Also what happens when a signer declines, a
// proposer tampers, a share is altered in transit, or the wrong device joins.
//
//   MONEROD_URL=http://127.0.0.1:18081/ MONERO_MULTISIG_DYLIB=... \
//     flutter test test/group_signing_test.dart

import 'dart:async';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_nearby.dart';
import 'link_support.dart';
import 'node_support.dart';
import 'support.dart';

/// What one side of a signing ended with.
typedef Outcome = ({SignedTransaction? signed, Object? error});

Future<Outcome> _outcome(Future<SignedTransaction> run) => run
    .timeout(const Duration(minutes: 1))
    .then<Outcome>((s) => (signed: s, error: null),
        onError: (Object e) => (signed: null, error: e));

void main() {
  setUpAll(loadLibrary);
  final skip = nodeUrl == null ? 'MONEROD_URL not set' : false;

  late NodeConnection node;
  late Group group;
  late List<GroupKeysHandle> keys;
  late List<WalletHandle> wallets;

  setUpAll(() async {
    if (nodeUrl == null) return;
    final url = nodeUrl!;
    node = NodeConnection(Uri.parse(url));
    final start = await height(url);
    if (start < 1500) await mine(url, 1500 - start, elsewhere);
    group = await Group.create(2, 3);
    keys = await group.runCeremony();
    final address = groupAddress(keys: keys[0], network: Network.mainnet);
    final restore = BigInt.from(await height(url));
    wallets = [
      for (final k in keys)
        await WalletHandle.newInstance(keys: k, restoreHeight: restore)
    ];
    // Several coinbases: some tests publish, and change stays locked.
    await mine(url, 6, address);
    await mine(url, 60, elsewhere);
    for (final w in wallets) {
      await w.sync_(node: node.call);
    }
  });
  tearDownAll(() {
    if (nodeUrl != null) node.close();
  });

  Member member(int index) => group.members[index - 1];

  Future<Uint8List> proposeBy(int proposer, List<int> signers) => step(
      'propose',
      () => propose(
            wallet: wallets[proposer - 1],
            keys: keys[proposer - 1],
            node: node.call,
            network: Network.mainnet,
            signers: Uint16List.fromList(signers),
            payments: [Payment(address: elsewhere, amount: BigInt.from(xmr))],
            priority: Priority.normal,
            maxFee: BigInt.from(xmr ~/ 10),
          ));

  /// Runs [proposer] coordinating and [joiner] joining over one link.
  Future<(Outcome, Outcome)> run({
    required int proposer,
    required int joiner,
    required Uint8List proposal,
    GroupKeysHandle? joinerKeys,
    DeviceKeysHandle? joinerDevice,
    WalletHandle? joinerWallet,
    Network joinerNetwork = Network.mainnet,
    BigInt? maxFee,
    FutureOr<bool> Function(SigningRequest request)? accept,
    Map<String, Object?>? Function(Map<String, Object?> message)? tamper,
  }) async {
    final (hub, end) = MemoryLink.pair(tamperA: tamper);
    final results = await Future.wait([
      _outcome(coordinateSigning(
          device: member(proposer).device,
          keys: keys[proposer - 1],
          wallet: wallets[proposer - 1],
          proposal: proposal,
          network: Network.mainnet,
          links: [hub])),
      _outcome(joinSigning(
          device: joinerDevice ?? member(joiner).device,
          keys: joinerKeys ?? keys[joiner - 1],
          wallet: joinerWallet ?? wallets[joiner - 1],
          link: end,
          network: joinerNetwork,
          maxFee: maxFee ?? BigInt.from(xmr ~/ 10),
          accept: accept ?? (_) => true)),
    ]);
    hub.close();
    end.close();
    return (results[0], results[1]);
  }

  BigInt reserved(int index) => wallets[index - 1].balance().reserved;

  test('a member that declines stops signing; nothing stays reserved',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    SigningRequest? seen;
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        accept: (request) {
          seen = request;
          return false;
        });
    // The member saw the proposal as it rebuilt it, from the right proposer.
    expect(seen!.proposer, 3);
    expect(seen!.summary.signers, [1, 3]);
    expect(seen!.summary.payments.single.amount, BigInt.from(xmr));
    expect(joined.error, isA<GroupProtocolException>());
    expect(hub.error, isA<GroupProtocolException>());
    expect((hub.error! as GroupProtocolException).reason, contains('declined'));
    expect(reserved(1), BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a fee above the member\'s limit is refused before the user is asked',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    final fee = (await summarize(keys: keys[0], proposal: proposal)).fee;
    var asked = false;
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        maxFee: fee - BigInt.one,
        accept: (_) => asked = true);
    expect(asked, isFalse);
    expect((joined.error! as GroupProtocolException).reason,
        'the fee is above the limit');
    expect(hub.error, isNotNull);
    expect(reserved(1), BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a proposal for another network is refused before the user is asked',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    var asked = false;
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        joinerNetwork: Network.stagenet,
        accept: (_) => asked = true);
    expect(asked, isFalse);
    expect((joined.error! as GroupProtocolException).reason,
        'the proposal is for another network');
    expect(hub.error, isNotNull);
    expect(reserved(1), BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a member whose wallet does not hold the inputs refuses to approve',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    // A wallet that never scanned the group's outputs: what a member sees
    // when a proposal spends something it does not count (for example a
    // burning-bug duplicate minted with the shared view key).
    final blind = await WalletHandle.newInstance(
        keys: keys[0], restoreHeight: BigInt.from(await height(nodeUrl!)));
    final (hub, joined) = await run(
        proposer: 3, joiner: 1, proposal: proposal, joinerWallet: blind);
    expect(joined.error, isA<MultisigError>());
    expect('${(joined.error! as MultisigError).message}',
        contains('not an output of this wallet'));
    expect(hub.error, isNotNull);
    expect(blind.balance().reserved, BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a withheld transaction and its retry can never both be paid',
      skip: skip, () async {
    final url = nodeUrl!;
    // The first attempt completes: the proposer holds a fully signed
    // transaction but tells the member it failed and asks for a retry.
    final first = await proposeBy(3, [1, 3]);
    final (held, _) = await run(proposer: 3, joiner: 1, proposal: first);
    expect(held.error, isNull);
    // The retry is built while the first is pending: it spends one of the
    // first's inputs, so the two conflict.
    final retry = await proposeBy(3, [1, 3]);
    final (paid, joined) = await run(proposer: 3, joiner: 1, proposal: retry);
    expect(paid.error, isNull);
    expect(joined.error, isNull);
    await paid.signed!.publish(node: node.call);
    await mine(url, 1, elsewhere);
    // The withheld transaction can no longer be published: a double spend.
    await expectLater(
        held.signed!.publish(node: node.call), throwsA(isA<MultisigError>()));
    for (final i in [1, 3]) {
      await wallets[i - 1].sync_(node: node.call);
      final hashes = wallets[i - 1].sent().map((t) => t.transaction).toList();
      expect(hashes.where((h) => _same(h, paid.signed!.hash())), hasLength(1));
      expect(hashes.where((h) => _same(h, held.signed!.hash())), isEmpty);
      // The first proposal is no longer pending: its input was spent.
      expect(reserved(i), BigInt.zero);
    }
  });

  test('a proposer cannot replay a signer into an old signing session',
      skip: skip, () async {
    // Each attempt's session includes the signer's fresh nonce: a proposer
    // that replaces it (to reuse a session in which the signer already sent
    // a preprocess, and frame it as equivocating) is refused.
    final proposal = await proposeBy(3, [1, 3]);
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        tamper: (m) {
          if (m['t'] != 'run') return m;
          final nonces = Map.of(m['nonces']! as Map);
          nonces['1'] = base64Of(Uint8List(32));
          return {...m, 'nonces': nonces};
        });
    expect((joined.error! as GroupProtocolException).reason,
        'the run does not include this member');
    expect(hub.error, isNotNull);
    expect(reserved(1), BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a run with aliased indexes is refused', skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        tamper: (m) {
          if (m['t'] != 'run') return m;
          final nonces = Map.of(m['nonces']! as Map);
          nonces['01'] = nonces['1'];
          return {...m, 'nonces': nonces};
        });
    expect((joined.error! as GroupProtocolException).reason, 'malformed run');
    expect(hub.error, isNotNull);
  });

  test('a proposal modified in transit is refused before anyone approves',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    var approvals = 0;
    var flipped = false;
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        accept: (_) {
          approvals++;
          return true;
        },
        tamper: (m) {
          if (!flipped && m['t'] == 'part') {
            flipped = true;
            final d = m['d']! as String;
            final i = d.length ~/ 2;
            return {
              ...m,
              'd': d.replaceRange(i, i + 1, d[i] == 'A' ? 'B' : 'A')
            };
          }
          return m;
        });
    expect(flipped, isTrue);
    expect(approvals, 0);
    // The envelope does not open: nobody is blamed.
    expect(joined.error,
        isA<MultisigError>().having((e) => e.participant, 'participant', null));
    expect(hub.error, isNotNull);
    expect(reserved(1), BigInt.zero);
    expect(reserved(3), BigInt.zero);
  });

  test('a device that is not a signer, or of another group, is refused',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    final (hub, joined) = await run(proposer: 3, joiner: 2, proposal: proposal);
    expect((hub.error! as GroupProtocolException).reason,
        'not one of the signers');
    expect(joined.error, isNotNull);

    final other = await Group.create(2, 3);
    final otherKeys = await other.runCeremony();
    final (hub2, joined2) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        joinerKeys: otherKeys[0],
        joinerDevice: other.members[0].device);
    expect((hub2.error! as GroupProtocolException).reason,
        'a member of another group');
    expect(joined2.error, isNotNull);
    for (final i in [1, 2, 3]) {
      expect(reserved(i), BigInt.zero);
    }
  });

  test('a share altered in transit fails, and the inputs stay reserved',
      skip: skip, () async {
    final proposal = await proposeBy(3, [1, 3]);
    // Envelopes from the proposer to the member, in order: the proposal, its
    // preprocess, its share.
    var envelope = -1;
    var flipped = false;
    final (hub, joined) = await run(
        proposer: 3,
        joiner: 1,
        proposal: proposal,
        tamper: (m) {
          if (m['t'] != 'part') return m;
          if (m['i'] == 0) envelope++;
          if (envelope == 2 && !flipped) {
            flipped = true;
            final d = m['d']! as String;
            final i = d.length ~/ 2;
            return {
              ...m,
              'd': d.replaceRange(i, i + 1, d[i] == 'A' ? 'B' : 'A')
            };
          }
          return m;
        });
    expect(flipped, isTrue);
    expect(joined.error, isNotNull);
    expect(hub.error, isNotNull);
    // Both shares left their devices: the proposer holds every share it
    // needs, so the inputs must not be offered to another proposal.
    expect(reserved(1), greaterThan(BigInt.zero));
    expect(reserved(3), greaterThan(BigInt.zero));
    final id = (await summarize(keys: keys[0], proposal: proposal)).id;
    expect(await wallets[0].forgetProposal(proposalId: id), isTrue);
    expect(await wallets[2].forgetProposal(proposalId: id), isTrue);
  });

  test('a message from a member that is not a signer is refused', skip: skip,
      () async {
    final proposal = await proposeBy(3, [1, 3]);
    final summary = await summarize(keys: keys[0], proposal: proposal);
    final (signer, _) = await SigningMember.start(
        device: member(1).device,
        keys: keys[0],
        wallet: wallets[0],
        proposal: proposal,
        summary: summary,
        network: Network.mainnet,
        session: summary.id);
    // Member 2 is in the group, so its signature verifies, but it does not
    // sign this proposal.
    final envelope = await seal(
        device: member(2).device,
        roster: group.roster,
        session: summary.id,
        kind: Kind.signingPreprocess,
        sender: 2,
        recipient: 1,
        sequence: 0,
        payload: [1, 2, 3]);
    await expectLater(
        signer.deliver(envelope),
        throwsA(isA<GroupProtocolException>()
            .having((e) => e.reason, 'reason', 'message from a non-signer')));
    expect(await wallets[0].forgetProposal(proposalId: summary.id), isTrue);
  });

  test('two signers sign through the proposer and both see the spend',
      skip: skip, () async {
    final url = nodeUrl!;
    final proposal = await proposeBy(3, [1, 3]);
    final summary = await summarize(keys: keys[2], proposal: proposal);
    final (hub, joined) = await run(proposer: 3, joiner: 1, proposal: proposal);
    expect(hub.error, isNull);
    expect(joined.error, isNull);
    final hash = hub.signed!.hash();
    expect(joined.signed!.hash(), hash);
    expect(joined.signed!.toBytes(), hub.signed!.toBytes());

    // The member publishes; either could.
    await step('publish', () => joined.signed!.publish(node: node.call));
    await mine(url, 1, elsewhere);
    for (final i in [1, 3]) {
      final w = wallets[i - 1];
      await step('sync', () => w.sync_(node: node.call));
      final sent = w.sent().where((s) => _same(s.proposalId, summary.id));
      expect(sent.single.transaction, hash);
      expect(sent.single.fee, summary.fee);
      expect(w.balance().reserved, BigInt.zero);
    }
  });

  test('two signers sign in person over nearby, and both sessions end done',
      skip: skip, () async {
    final url = nodeUrl!;
    final proposal = await proposeBy(3, [1, 3]);
    final (a, b) = FakeRadio.pair();
    final users = <FakeUser>[];
    SigningRequest? seen;
    final results = await Future.wait([
      coordinateNearbySigning(
          device: member(3).device,
          keys: keys[2],
          wallet: wallets[2],
          proposal: proposal,
          network: Network.mainnet,
          transports: () => a,
          onSession: (_, s) => users.add(FakeUser(s))),
      joinNearbySigning(
          device: member(1).device,
          keys: keys[0],
          wallet: wallets[0],
          network: Network.mainnet,
          maxFee: BigInt.from(xmr ~/ 10),
          transport: b,
          onSession: (s) => users.add(FakeUser(s)),
          accept: (r) {
            seen = r;
            return true;
          }),
    ]).timeout(const Duration(minutes: 1));
    expect(seen!.proposer, 3);
    expect(results[0].hash(), results[1].hash());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    for (final u in users) {
      expect(u.phase, NearbyPhase.done);
    }
    expect(users[0].code, users[1].code);
    await results[0].publish(node: node.call);
    await mine(url, 1, elsewhere);
    for (final w in [wallets[0], wallets[2]]) {
      await w.sync_(node: node.call);
      expect(
          w.sent().any((t) => _same(t.transaction, results[0].hash())), isTrue);
    }
  });
}

bool _same(List<int> a, List<int> b) =>
    a.length == b.length &&
    Iterable.generate(a.length).every((i) => a[i] == b[i]);
