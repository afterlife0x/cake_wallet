// A member's backup file through the store, renaming, and the exchange of
// payments between two members.
//
//   MONERO_MULTISIG_DYLIB=<path to libmonero_multisig_ffi.dylib> flutter test

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_multisig/src/app/store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monero_multisig/monero_multisig.dart' show MultisigVault;

import 'link_support.dart';
import 'support.dart';

Future<bool> _allow(BuildContext _) async => true;

const _passphrase = 'orange kettle 42 river';

void main() {
  setUpAll(loadLibrary);

  late List<Directory> roots;
  setUp(() => roots = []);
  tearDown(() async {
    for (final root in roots) {
      await root.delete(recursive: true);
    }
  });

  Future<MultisigStore> phone() async {
    final root = await Directory.systemTemp.createTemp('phone');
    roots.add(root);
    return MultisigStore(root, authorize: _allow)
      ..unlockWith(WrappingKeyHandle(key: randomBytes(32)));
  }

  /// Member 2 of a new 2-of-3 group, complete and checked, on [store].
  Future<(Group, List<GroupKeysHandle>, MultisigGroupMeta)> memberTwo(
      MultisigStore store) async {
    final group = await Group.create(2, 3);
    final keys = await group.runCeremony();
    final meta = await store.saveNew(
        name: 'Family',
        device: group.members[1].device,
        keys: keys[1],
        network: Network.stagenet,
        restoreHeight: 1234);
    meta
      ..commits = {
        1: await keys[0].commit(device: group.members[0].device),
        3: await keys[2].commit(device: group.members[2].device),
      }
      ..complete = true
      ..verified = true;
    await store.saveMeta(meta);
    return (group, keys, meta);
  }

  test('concurrent opens share one group and lock clears it', () async {
    final store = await phone();
    final (_, _, meta) = await memberTwo(store);
    final first = store.open(meta);
    final second = store.open(meta);
    expect(identical(await first, await second), isTrue);
    store.lock();
    expect(store.opened(meta.id), isNull);
    await expectLater(store.open(meta), throwsStateError);
  });

  test('a signing checkpoint requires the verified open group', () async {
    final store = await phone();
    final (_, _, meta) = await memberTwo(store);
    final group = await store.open(meta);
    final checkpoint = store.signingPersistence(group);
    await checkpoint.save();
    meta.verified = false;
    expect(checkpoint.checkActive, throwsStateError);
    expect(checkpoint.save, throwsStateError);
    meta.verified = true;
    checkpoint.checkActive();
    store.lock();
    expect(checkpoint.checkActive, throwsStateError);
    expect(checkpoint.save, throwsStateError);
  });

  test('a reopened store never joins a sync from before lock', () async {
    final start = Completer<void>(), release = Completer<void>();
    var requests = 0;
    final key = randomBytes(32);
    final root = await Directory.systemTemp.createTemp('sync-lock');
    roots.add(root);
    final store = MultisigStore(root,
        authorize: _allow,
        host: MultisigHost(
            network: Network.stagenet,
            node: () async {
              if (++requests == 1) {
                start.complete();
                await release.future;
                return MultisigNode(Uri.parse('https://unused.invalid/'),
                    httpClient: () => throw StateError('Unexpected HTTP'));
              }
              throw const MultisigNodeUnavailable('offline');
            }))
      ..unlockWith(WrappingKeyHandle(key: key));
    final (_, _, meta) = await memberTwo(store);
    final old = await store.open(meta);
    final first = store.syncGroup(old);
    final stopped = expectLater(first, throwsStateError);
    await start.future;
    store.lock();
    store.unlockWith(WrappingKeyHandle(key: key));
    final current = await store.open(meta);
    final second = store.syncGroup(current);
    final offline =
        expectLater(second, throwsA(isA<MultisigNodeUnavailable>()));
    release.complete();
    await Future.wait([stopped, offline]);
    expect(requests, 2);
    expect(store.opened(meta.id), same(current));
    await expectLater(store.saveWallet(old), throwsStateError);
    await store.saveWallet(current);
    store.lock();
    key.fillRange(0, key.length, 0);
  });

  test('a backup file makes a new phone the same member', () async {
    final old = await phone();
    final (group, keys, meta) = await memberTwo(old);
    final file = await old.exportBackup(await old.open(meta), _passphrase);
    expect(isMemberBackup(file: file), isTrue);
    expect(utf8.decode(file, allowMalformed: true), isNot(contains('Family')),
        reason: 'the details are encrypted too');

    final fresh = await phone();
    final restored = await fresh.restoreBackup(file, _passphrase);
    expect(restored.id, meta.id);
    expect(restored.name, 'Family');
    expect((restored.threshold, restored.participants, restored.me), (2, 3, 2));
    expect(restored.network, Network.stagenet);
    expect(restored.restoreHeight, 1234);
    expect(restored.complete, isTrue, reason: 'the commits came along');
    expect(restored.verified, isTrue);
    expect(restored.backedUp, isNotNull);
    expect((await fresh.groups()).single.id, meta.id);

    // The restored phone signs as member 2: member 1 accepts its commit.
    final opened = await fresh.open(restored);
    final commit = await opened.keys.commit(device: opened.device);
    expect(keys[0].verifyCommit(index: 2, signature: commit), isTrue);
    expect(opened.device.publicKeys(), group.members[1].device.publicKeys());
    expect(opened.wallet.height(), isNull, reason: 'scanned again from 1234');

    // Twice on one phone is refused: it would replace the share in use.
    await expectLater(fresh.restoreBackup(file, _passphrase),
        throwsA(isA<MultisigGroupExists>()));
  });

  test('the app and the standalone SDK exchange member backups', () async {
    final old = await phone();
    final (_, _, meta) = await memberTwo(old);
    final file = await old.exportBackup(await old.open(meta), _passphrase);
    final vault = MultisigVault.fromKey(randomBytes(32));
    try {
      final restored = await vault.restore(file, passphrase: _passphrase);
      final group = await vault.inspect(restored.record);
      expect(group.complete, isTrue);
      expect(group.member, 2);
      final exported = await vault.backup(restored.record,
          name: restored.name,
          network: restored.network,
          restoreHeight: restored.restoreHeight,
          passphrase: _passphrase);
      final fresh = await phone();
      final back = await fresh.restoreBackup(exported, _passphrase);
      expect((back.id, back.network, back.restoreHeight, back.name),
          (meta.id, meta.network, meta.restoreHeight, meta.name));
      expect(back.complete, isTrue);
      expect(back.verified, isFalse);
    } finally {
      vault.close();
    }
  });

  test('only the passphrase opens a backup, and only a backup is taken',
      () async {
    final old = await phone();
    final (_, _, meta) = await memberTwo(old);
    final file = await old.exportBackup(await old.open(meta), _passphrase);
    final fresh = await phone();
    await expectLater(fresh.restoreBackup(file, 'orange kettle 42 rivet'),
        throwsMultisig(ErrorKind.storage));
    final changed = Uint8List.fromList(file)..[file.length - 3] ^= 1;
    await expectLater(fresh.restoreBackup(changed, _passphrase),
        throwsMultisig(ErrorKind.storage));
    expect(isMemberBackup(file: utf8.encode('not a backup at all')), isFalse);
    await expectLater(
        fresh.restoreBackup(
            Uint8List.fromList(utf8.encode('x' * 200)), _passphrase),
        throwsMultisig(ErrorKind.badInput));
    expect(await fresh.groups(), isEmpty);
    // A short passphrase is refused when the file is made.
    await expectLater(old.exportBackup(await old.open(meta), 'short'),
        throwsMultisig(ErrorKind.badInput));
  });

  test('a renamed group keeps a clean name, on this phone only', () async {
    final store = await phone();
    final (_, _, meta) = await memberTwo(store);
    expect(await store.renameGroup(meta, '  Holiday\u202e  fund \n'),
        'Holiday fund');
    expect((await store.groups()).single.name, 'Holiday fund');
    expect(await store.renameGroup(meta, '   '), 'Holiday fund',
        reason: 'an empty name keeps the old one');
    expect(MultisigStore.backupFileName(meta),
        'Holiday fund - member 2.cakemultisig');
  });

  test('older group records without a backup date still read', () {
    final meta = MultisigGroupMeta.fromJson({
      'id': 'aa',
      'name': 'Old',
      'threshold': 2,
      'participants': 2,
      'me': 1,
      'network': 'mainnet',
      'restoreHeight': 1,
      'complete': true,
      'verified': true,
      'commits': <String, Object?>{},
    });
    expect(meta.backedUp, isNull);
    final again = MultisigGroupMeta.fromJson(
        (meta..backedUp = DateTime.utc(2026, 12, 10)).toJson());
    expect(again.backedUp, DateTime.utc(2026, 12, 10));
  });

  group('exchanging payments', () {
    test('two members with nothing new exchange nothing', () async {
      final group = await Group.create(2, 3);
      final keys = await group.runCeremony();
      final wallets = [
        for (final k in keys)
          await WalletHandle.newInstance(keys: k, restoreHeight: BigInt.one)
      ];
      final (a, b) = MemoryLink.pair();
      final result = await Future.wait([
        exchangeSpends(keys: keys[0], wallet: wallets[0], link: a, first: true),
        exchangeSpends(
            keys: keys[2], wallet: wallets[2], link: b, first: false),
      ]);
      expect(result, [isEmpty, isEmpty]);
    });

    test('a phone of another group, or the same member twice, is refused',
        () async {
      final group = await Group.create(2, 2);
      final keys = await group.runCeremony();
      final other = await (await Group.create(2, 2)).runCeremony();
      final wallet = await WalletHandle.newInstance(
          keys: keys[0], restoreHeight: BigInt.one);
      final stranger = await WalletHandle.newInstance(
          keys: other[1], restoreHeight: BigInt.one);
      var (a, b) = MemoryLink.pair();
      await expectLater(
          Future.wait([
            exchangeSpends(keys: keys[0], wallet: wallet, link: a, first: true),
            exchangeSpends(
                keys: other[1], wallet: stranger, link: b, first: false),
          ]),
          throwsA(isA<GroupProtocolException>()));

      // Member 1's backup restored on a second phone while the first is in
      // use: the exchange says so.
      final copy = await WalletHandle.newInstance(
          keys: keys[0], restoreHeight: BigInt.one);
      (a, b) = MemoryLink.pair();
      final first =
          exchangeSpends(keys: keys[0], wallet: wallet, link: a, first: true);
      final second =
          exchangeSpends(keys: keys[0], wallet: copy, link: b, first: false);
      for (final side in [first, second]) {
        await expectLater(
            side,
            throwsA(isA<GroupProtocolException>()
                .having((e) => e.reason, 'reason', contains('same member'))));
      }
    });
  });
}
