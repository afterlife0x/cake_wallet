// Laboratory-only integration across packages. Run SDK/verify_app_store.py.
// No platform authentication, live wallet, remote node or transaction submission.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_multisig/src/app/store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../monero_multisig/test/synthetic_node.dart';
import 'link_support.dart';
import 'support.dart';

const _network = Network.stagenet;

final class _Connection extends NodeConnection {
  _Connection(this.chain) : super(Uri.parse('https://fixture.invalid/'));
  final SyntheticNode chain;
  @override
  Future<NodeResponse> call(NodeRequest request) => chain.call(request);
}

final class _Node extends MultisigNode {
  _Node(this.chain) : super(Uri.parse('https://fixture.invalid/'));
  final SyntheticNode chain;
  @override
  NodeConnection connect() => _Connection(chain);
}

// Only the node is simulated. The app opens, seals, writes and reloads
// every member through its real MultisigStore implementation.
final class _Store extends MultisigStore {
  _Store(super.root, this.chain) : super(authorize: (_) async => false);
  final SyntheticNode? chain;
  bool refuseMeta = false;
  @override
  Future<void> saveMeta(MultisigGroupMeta meta) {
    if (refuseMeta) throw const FileSystemException('Test metadata failure');
    return super.saveMeta(meta);
  }

  @override
  Future<MultisigNode> node([Network? network]) async {
    if (network != _network || chain == null)
      throw StateError('Unexpected node request');
    return _Node(chain!);
  }

  Future<OpenGroup> reopen() async => open((await groups()).single);
}

final class _Phones {
  _Phones(this.root, this.keys);
  final Directory root;
  final Uint8List keys;
  List<_Store> open(SyntheticNode? chain) => [
        for (var i = 0; i < 3; i++)
          _Store(Directory.fromUri(root.uri.resolve('member-$i/')), chain)
            ..unlockWith(WrappingKeyHandle(
                key: Uint8List.sublistView(keys, 32 * i, 32 * (i + 1))))
      ];
  File get expected => File.fromUri(root.uri.resolve('expected.json'));
}

Future<void> _recover(_Phones phones) async {
  final expected =
      jsonDecode(await phones.expected.readAsString()) as Map<String, dynamic>;
  final stores = phones.open(null);
  try {
    for (final (i, store) in stores.indexed) {
      final group = await store.reopen();
      expect(group.meta.me, i + 1);
      expect(group.meta.usable, isTrue);
      expect(group.meta.id, expected['group']);
      final balance = group.wallet.balance();
      expect(balance.total.toString(), expected['total']);
      if (i == 1) {
        expect(group.wallet.pending(), isEmpty);
        expect(balance.reserved, BigInt.zero);
        expect(balance.unlocked, balance.total);
      } else {
        final pending = group.wallet.pending().single;
        expect(base64.encode(pending.id), expected['id']);
        expect(pending.payments.toString(), expected['amount']);
        expect(pending.fee.toString(), expected['fee']);
        expect(balance.reserved, balance.total);
        expect(balance.reserved, greaterThan(BigInt.zero));
        expect(balance.unlocked, BigInt.zero);
      }
    }
  } finally {
    for (final store in stores) {
      store.lock();
    }
  }
}

Future<void> _exercise(_Phones phones, {required bool interrupt}) async {
  final group = await Group.create(2, 3);
  final keys = await group.runCeremony();
  final payee = await (await Group.create(2, 2)).runCeremony();
  final destination = groupAddress(keys: payee.first, network: _network);
  final chain = await SyntheticNode.load(
      groupAddress(keys: keys.first, network: _network));
  var stores = phones.open(chain);
  try {
    for (final (i, store) in stores.indexed) {
      final meta = await store.saveNew(
          name: 'Test group',
          device: group.members[i].device,
          keys: keys[i],
          network: _network,
          restoreHeight: chain.start);
      for (final (j, other) in keys.indexed) {
        if (j != i)
          meta.commits[j + 1] =
              await other.commit(device: group.members[j].device);
      }
      meta.complete = isGroupComplete(keys[i], meta.commits);
      expect(meta.complete, isTrue);
      meta.verified = true;
      await store.saveMeta(meta);
      await store.syncGroup(await store.open(meta));
    }

    Future<List<OpenGroup>> reload() async {
      for (final store in stores) {
        store.lock();
      }
      stores = phones.open(chain);
      return Future.wait(stores.map((store) => store.reopen()));
    }

    var opened = await reload();
    final a = opened.first, b = opened.last;
    final amount = BigInt.from(1000000000000),
        maxFee = BigInt.from(100000000000);
    final proposal = await propose(
        wallet: a.wallet,
        keys: a.keys,
        node: chain.call,
        network: _network,
        signers: Uint16List.fromList([1, 3]),
        payments: [Payment(address: destination, amount: amount)],
        priority: Priority.normal,
        maxFee: maxFee);
    final summary = await summarize(keys: a.keys, proposal: proposal);
    await phones.expected.writeAsString(
        jsonEncode({
          'group': a.meta.id,
          'id': base64.encode(summary.id),
          'total': summary.inputsTotal.toString(),
          'amount': amount.toString(),
          'fee': summary.fee.toString()
        }),
        flush: true);
    final (member, leader) = MemoryLink.pair(tamperA: (message) {
      // Both shares have been exchanged before the cosigner reports.
      if (interrupt && message['t'] == 'done') exit(73);
      return message;
    });
    final signed = await Future.wait([
      coordinateSigning(
          device: a.device,
          keys: a.keys,
          wallet: a.wallet,
          proposal: proposal,
          network: _network,
          links: [leader],
          persistence: stores.first.signingPersistence(a)),
      joinSigning(
          device: b.device,
          keys: b.keys,
          wallet: b.wallet,
          link: member,
          network: _network,
          maxFee: maxFee,
          persistence: stores.last.signingPersistence(b),
          accept: (request) {
            expect(request.proposer, 1);
            expect(request.summary.id, summary.id);
            expect(request.summary.payments.single.address, destination);
            expect(request.summary.payments.single.amount, amount);
            return true;
          })
    ]).timeout(const Duration(seconds: 30));
    member.close();
    leader.close();
    expect(interrupt, isFalse);
    expect(signed.first.toBytes(), signed.last.toBytes());
    final hash = signed.first.hash();
    final id =
        summary.id.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    // Same local marker as SendPage after a successful submission. The
    // actual transaction is only included in our synthetic chain.
    a.meta.published.add(id);
    await stores.first.saveMeta(a.meta);
    final replace =
        await chain.include((hash: hash, transaction: signed.first.toBytes()));
    for (final transaction in signed) {
      transaction.dispose();
    }
    opened = await reload();
    for (final (i, store) in stores.indexed) {
      if (i != 1) expect(opened[i].wallet.pending().single.id, summary.id);
      await store.syncGroup(opened[i]);
    }
    final (left, right) = MemoryLink.pair();
    final sender = opened.first, observer = opened[1];
    final records = await Future.wait([
      exchangeSpends(
          keys: sender.keys, wallet: sender.wallet, link: left, first: true),
      exchangeSpends(
          keys: observer.keys,
          wallet: observer.wallet,
          link: right,
          first: false)
    ]);
    left.close();
    right.close();
    expect(records.first, isEmpty);
    expect(records.last, hasLength(1));
    expect((await stores[1].learnSpends(observer, records.last)).learned, 1);
    expect((await stores[1].learnSpends(observer, records.last)).known, 1);
    opened = await reload();
    for (final g in opened) {
      expect(g.wallet.sent().single.transaction, hash);
      expect(g.wallet.balance().total, summary.change);
      expect(g.wallet.pending(), isEmpty);
    }
    replace();
    for (final (i, store) in stores.indexed) {
      if (i == 1) {
        // The native scan has already advanced when the metadata write fails.
        // A later save must retry the marker even without a new rollback.
        store.refuseMeta = true;
        await expectLater(
            store.syncGroup(opened[i]), throwsA(isA<FileSystemException>()));
        store.refuseMeta = false;
        await store.saveWallet(opened[i]);
      } else {
        await store.syncGroup(opened[i]);
      }
    }
    opened = await reload();
    for (final g in opened) {
      expect(g.wallet.sent(), isEmpty);
      expect(g.wallet.balance().total, summary.inputsTotal);
      expect(g.wallet.pending().single.id, summary.id);
      expect(g.wallet.balance().reserved, summary.inputsTotal);
      expect(g.wallet.balance().unlocked, BigInt.zero);
    }
    for (final (i, g) in opened.indexed) {
      expect(g.meta.published, contains(id));
      expect(await stores[i].releaseUnpublished(g, summary.id), isFalse);
      expect(g.wallet.pending().single.id, summary.id);
    }
  } finally {
    for (final store in stores) {
      store.lock();
    }
  }
}

void main() {
  setUpAll(loadLibrary);
  test('2 of 3 payment in the shared Flutter store', () async {
    final directory = Directory(Platform.environment['MULTISIG_TEST_ROOT']!);
    // Keep stdin open while the engine launches the block generator.
    final keys = Uint8List(96);
    for (var i = 0; i < keys.length; i++) {
      final byte = stdin.readByteSync();
      if (byte < 0) throw StateError('Incomplete test input');
      keys[i] = byte;
    }
    final phones = _Phones(directory, keys);
    try {
      if (Platform.environment['MULTISIG_TEST_PHASE'] == 'recover') {
        await _recover(phones);
        return;
      }
      expect(Platform.environment['MULTISIG_TEST_PHASE'], 'sign');
      expect(directory.listSync(), isEmpty);
      final normal = await directory.createTemp('normal-');
      await _exercise(_Phones(normal, keys), interrupt: false);
      print(
          'PASS 2 of 3, non-signer reconciliation, repeated exchange and reorganization');
      await _exercise(phones, interrupt: true);
      fail('Expected interruption');
    } finally {
      keys.fillRange(0, keys.length, 0);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
