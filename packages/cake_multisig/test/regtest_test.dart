// The whole multisig cycle from Dart against the official monerod on a local
// regtest chain: ceremony, three wallets syncing, a proposal every member
// summarizes on its own, threshold signing over sealed envelopes,
// publication, and the spend seen by every member, including the one that
// did not sign, and a member that was never shown the proposal learning it
// from one that was.
//
//   MONEROD_URL=http://127.0.0.1:18081/ MONERO_MULTISIG_DYLIB=... \
//     flutter test test/regtest_test.dart
//
// monerod: --regtest --offline --fixed-difficulty=1 --rpc-bind-ip=127.0.0.1.
// MONEROD_LOGIN_URL (optional, a second node started with --rpc-login
// user:pass) also checks digest authentication.

import 'dart:async';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_multisig/src/app/store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'link_support.dart';
import 'node_support.dart';
import 'support.dart';

void main() {
  setUpAll(loadLibrary);

  test('a 2-of-3 group receives, spends, and every member sees it',
      skip: nodeUrl == null ? 'MONEROD_URL not set' : false, () async {
    final url = nodeUrl!;
    final node = NodeConnection(Uri.parse(url));
    addTearDown(node.close);

    // Decoy selection needs a chain of about 1,500 blocks.
    final start = await height(url);
    if (start < 1500) await mine(url, 1500 - start, elsewhere);

    final group = await Group.create(2, 3);
    final keys = await group.runCeremony();
    final address = groupAddress(keys: keys[0], network: Network.mainnet);
    for (final k in keys) {
      expect(groupAddress(keys: k, network: Network.mainnet), address);
    }

    final restoreHeight = await height(url);
    final wallets = [
      for (final k in keys)
        await WalletHandle.newInstance(
            keys: k, restoreHeight: BigInt.from(restoreHeight))
    ];
    // Member 2 on a phone that is never shown the proposal.
    final absent = await WalletHandle.newInstance(
        keys: keys[1], restoreHeight: BigInt.from(restoreHeight));

    // One coinbase to the group, then 60 blocks so it unlocks.
    await mine(url, 1, address);
    await mine(url, 60, elsewhere);
    for (final w in wallets) {
      final report = await step('first sync', () => w.sync_(node: node.call));
      expect(report.scanned, greaterThan(BigInt.from(60)));
    }
    final funded = wallets[0].balance();
    expect(funded.total, greaterThan(BigInt.zero));
    expect(funded.unlocked, funded.total);
    for (final w in wallets) {
      expect(w.balance().total, funded.total);
      expect(w.received().length, 1);
    }

    // Member 1 proposes; signers 1 and 3.
    final proposal = await step(
        'propose',
        () => propose(
              wallet: wallets[0],
              keys: keys[0],
              node: node.call,
              network: Network.mainnet,
              signers: Uint16List.fromList([1, 3]),
              payments: [Payment(address: elsewhere, amount: BigInt.from(xmr))],
              priority: Priority.normal,
              maxFee: BigInt.from(xmr ~/ 10),
            ));
    // A fee above the app's limit is refused.
    await expectLater(
        propose(
          wallet: wallets[0],
          keys: keys[0],
          node: node.call,
          network: Network.mainnet,
          signers: Uint16List.fromList([1, 3]),
          payments: [Payment(address: elsewhere, amount: BigInt.from(xmr))],
          priority: Priority.normal,
          maxFee: BigInt.one,
        ),
        throwsMultisig(ErrorKind.node));
    // Every member reconstructs the same summary on its own.
    final summaries = [
      for (final k in keys)
        await step('summarize', () => summarize(keys: k, proposal: proposal))
    ];
    final summary = summaries.first;
    for (final s in summaries) {
      expect(s.id, summary.id);
      expect(s.fee, summary.fee);
      expect(s.change, summary.change);
      expect(s.payments.single.address, elsewhere);
      expect(s.payments.single.amount, BigInt.from(xmr));
    }
    expect(summary.signers, [1, 3]);
    expect(summary.fee, greaterThan(BigInt.zero));
    expect(
        summary.inputsTotal, BigInt.from(xmr) + summary.fee + summary.change);

    // Signers approve (which reserves the inputs); member 2 only tracks it.
    final one = await SigningSession.approve(
        keys: keys[0],
        wallet: wallets[0],
        proposal: proposal,
        network: Network.mainnet);
    final three = await SigningSession.approve(
        keys: keys[2],
        wallet: wallets[2],
        proposal: proposal,
        network: Network.mainnet);
    // Member 2 tracks it while a sync of its wallet is in flight: the sync
    // must not overwrite that change.
    final gate = Completer<void>();
    var waiting = false;
    final inFlight = wallets[1].sync_(node: (request) async {
      waiting = true;
      await gate.future;
      return node.call(request);
    });
    while (!waiting) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await wallets[1].trackProposal(keys: keys[1], proposal: proposal);
    gate.complete();
    await expectLater(inFlight, throwsMultisig(ErrorKind.wrongState));
    await step('sync again', () => wallets[1].sync_(node: node.call));
    for (final w in wallets) {
      expect(w.balance().reserved, w.balance().total);
      expect(w.balance().unlocked, BigInt.zero);
    }

    // Preprocesses and shares travel in envelopes whose session is the
    // proposal's id.
    final [m1, _, m3] = group.members;
    final signingInbox1 = InboxHandle(session: summary.id);
    final signingInbox3 = InboxHandle(session: summary.id);
    Future<IndexedBytes> carry(Member from, Member to, InboxHandle inbox,
        Kind kind, List<int> payload) async {
      final envelope = await seal(
          device: from.device,
          roster: group.roster,
          session: summary.id,
          kind: kind,
          sender: from.index,
          recipient: to.index,
          sequence: 0,
          payload: payload);
      final r = await inbox.receive(
          device: to.device,
          roster: group.roster,
          me: to.index,
          envelope: envelope);
      return IndexedBytes(index: r.sender, bytes: r.payload);
    }

    final p3at1 = await carry(
        m3, m1, signingInbox1, Kind.signingPreprocess, three.preprocess());
    final p1at3 = await carry(
        m1, m3, signingInbox3, Kind.signingPreprocess, one.preprocess());
    final share1 = await one.sign(preprocesses: [p3at1]);
    final share3 = await three.sign(preprocesses: [p1at3]);
    final s3at1 = await carry(m3, m1, signingInbox1, Kind.signingShare, share3);
    final s1at3 = await carry(m1, m3, signingInbox3, Kind.signingShare, share1);
    final signed1 = await step('complete', () => one.complete(shares: [s3at1]));
    final signed3 = await three.complete(shares: [s1at3]);
    expect(signed1.hash(), signed3.hash());

    await step('publish', () => signed1.publish(node: node.call));
    await mine(url, 1, elsewhere);

    for (final w in wallets) {
      await step('sync after spend', () => w.sync_(node: node.call));
      final sent = w.sent();
      expect(sent.length, 1, reason: 'every member sees the spend');
      expect(sent.single.transaction, signed1.hash());
      expect(sent.single.proposalId, summary.id);
      expect(sent.single.payments, BigInt.from(xmr));
      expect(sent.single.fee, summary.fee);
      final received = w.received();
      expect(received.first.spentIn, signed1.hash());
      // The change comes back to the group.
      expect(received.where((r) => r.change).single.amount, summary.change);
      expect(w.balance().total, summary.change);
      expect(w.balance().reserved, BigInt.zero);
    }

    // The phone that was never shown the proposal sees the change arrive
    // but still counts the spent output, until it updates with a member who
    // took part.
    await step('absent sync', () => absent.sync_(node: node.call));
    expect(absent.sent(), isEmpty);
    expect(absent.balance().total, funded.total + summary.change);
    final (fromOne, toOne) = MemoryLink.pair();
    final exchanged = await Future.wait([
      exchangeSpends(
          keys: keys[0], wallet: wallets[0], link: fromOne, first: true),
      exchangeSpends(keys: keys[1], wallet: absent, link: toOne, first: false),
    ]);
    expect(exchanged[0], isEmpty, reason: 'member 2 knew nothing new');
    expect(exchanged[1].length, 1);
    final learned = await step('learn',
        () => absent.learnSpends(records: exchanged[1], node: node.call));
    expect(learned.learned, 1);
    expect(absent.sent().single.transaction, signed1.hash());
    expect(absent.balance().total, wallets[1].balance().total);
    // Already known now; a damaged record is refused, not trusted.
    final again = await absent.learnSpends(
        records: [exchanged[1].single, Uint8List.fromList([1, 2, 3])],
        node: node.call);
    expect((again.known, again.refused), (1, 1));

    // The state survives sealing; the restored wallet keeps syncing.
    final key = WrappingKeyHandle(key: randomBytes(32));
    final restored = await openWallet(
        key: key,
        keys: keys[1],
        record: await sealWallet(key: key, wallet: wallets[1]));
    expect(restored.balance().total, wallets[1].balance().total);
    expect(restored.height(), wallets[1].height());
    await mine(url, 1, elsewhere);
    final report = await restored.sync_(node: node.call);
    expect(report.scanned, BigInt.one);
  }, timeout: const Timeout(Duration(minutes: 10)));

  test(
      'getters answer while a sync waits on the node; a second sync is refused',
      skip: nodeUrl == null ? 'MONEROD_URL not set' : false, () async {
    final node = NodeConnection(Uri.parse(nodeUrl!));
    addTearDown(node.close);
    final keys = await (await Group.create(2, 3)).runCeremony();
    final wallet = await WalletHandle.newInstance(
        keys: keys[0], restoreHeight: BigInt.from(await height(nodeUrl!) - 20));
    final gate = Completer<void>();
    var requests = 0;
    Future<NodeResponse> slow(NodeRequest request) async {
      requests++;
      await gate.future;
      return node.call(request);
    }

    final sync = wallet.sync_(node: slow);
    // The sync is now waiting on Dart for its first answer.
    while (requests == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final watch = Stopwatch()..start();
    expect(wallet.balance().total, BigInt.zero);
    expect(wallet.height(), isNull);
    expect(watch.elapsedMilliseconds, lessThan(1000));
    await expectLater(
        wallet.sync_(node: node.call), throwsMultisig(ErrorKind.wrongState));
    gate.complete();
    final report = await sync;
    expect(report.scanned, greaterThan(BigInt.zero));
    expect(wallet.height(), isNotNull);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a node failure is an error, not a crash', () async {
    final keys = await (await Group.create(2, 3)).runCeremony();
    final wallet = await WalletHandle.newInstance(
        keys: keys[0], restoreHeight: BigInt.zero);
    // Nothing listens on port 9.
    final nowhere = NodeConnection(Uri.parse('http://127.0.0.1:9/'),
        timeout: const Duration(seconds: 5));
    await expectLater(
        wallet.sync_(node: nowhere.call), throwsMultisig(ErrorKind.node));
    // A callback that throws is caught by NodeConnection's contract only;
    // the wallet is still usable afterwards.
    expect(wallet.height(), isNull);
  });

  test('digest authentication',
      skip: loginNodeUrl == null ? 'MONEROD_LOGIN_URL not set' : false,
      () async {
    final url = loginNodeUrl!;
    const login = 'user:pass';
    await mine(url, 2, elsewhere, login);
    final node = NodeConnection(Uri.parse(url));
    addTearDown(node.close);
    final keys = await (await Group.create(2, 3)).runCeremony();
    final wallet = await WalletHandle.newInstance(
        keys: keys[0], restoreHeight: BigInt.zero);
    await expectLater(
        wallet.sync_(node: node.call), throwsMultisig(ErrorKind.node));
    await expectLater(
        wallet.sync_(
            node: node.call,
            login: NodeLogin(username: 'user', password: 'wrong')),
        throwsMultisig(ErrorKind.node));
    final report = await wallet.sync_(
        node: node.call, login: NodeLogin(username: 'user', password: 'pass'));
    expect(report.height, BigInt.from(await height(url, login) - 1));
  });

  test('a new group\'s restore height comes from a node with a login',
      skip: loginNodeUrl == null ? 'MONEROD_LOGIN_URL not set' : false,
      () async {
    final url = loginNodeUrl!;
    final uri = Uri.parse(url);
    await expectLater(
        chainHeight(MultisigNode(uri)), throwsMultisig(ErrorKind.node));
    await expectLater(
        chainHeight(MultisigNode(uri,
            login: const NodeLogin(username: 'user', password: 'wrong'))),
        throwsMultisig(ErrorKind.node));
    expect(
        await chainHeight(MultisigNode(uri,
            login: const NodeLogin(username: 'user', password: 'pass'))),
        await height(url, 'user:pass'));
  });

  test('a new group\'s restore height is the node\'s block count',
      skip: nodeUrl == null ? 'MONEROD_URL not set' : false, () async {
    final url = nodeUrl!;
    expect(await chainHeight(MultisigNode(Uri.parse(url))), await height(url));
  });
}
