import 'dart:io';
import 'dart:typed_data';

import 'package:cake_multisig/cake_multisig.dart';
import 'package:cake_multisig/src/app/store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<bool> _allow(BuildContext _) async => true;

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('store'));
  tearDown(() => root.delete(recursive: true));

  var tor = false;
  final host = MultisigHost(
    network: Network.mainnet,
    node: () async {
      if (tor) throw const MultisigNodeUnavailable('tor');
      return MultisigNode(Uri.parse('http://host-node/'));
    },
    checkDirectConnection: () async {
      if (tor) throw const MultisigNodeUnavailable('tor');
    },
  );

  test('with a host, mainnet groups use the host node', () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    expect(await store.network(), Network.mainnet);
    expect((await store.node()).uri.host, 'host-node');
    expect((await store.node(Network.mainnet)).uri.host, 'host-node');
  });

  test('the test network creates groups on stagenet with its own node',
      () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    await store.saveSettings(const MultisigSettings(
        node: 'http://stagenet-node:38081/',
        network: Network.stagenet,
        testNetwork: true));
    expect(await store.network(), Network.stagenet);
    expect((await store.node()).uri.host, 'stagenet-node');
    // A mainnet group still uses the host node, never the test one.
    expect((await store.node(Network.mainnet)).uri.host, 'host-node');
  });

  test('a stagenet group keeps its node when the test network is off',
      () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    await store.saveSettings(const MultisigSettings(
        node: 'http://stagenet-node:38081/', network: Network.stagenet));
    expect(await store.network(), Network.mainnet);
    expect((await store.node(Network.stagenet)).uri.host, 'stagenet-node');
  });

  test('no test node: a clear error, not a mainnet node', () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    await expectLater(
        store.node(Network.stagenet), throwsA(isA<MultisigNodeUnavailable>()));
  });

  test('Tor blocks the test node too', () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    await store.saveSettings(const MultisigSettings(
        node: 'http://stagenet-node:38081/',
        network: Network.stagenet,
        testNetwork: true));
    tor = true;
    addTearDown(() => tor = false);
    await expectLater(store.node(), throwsA(isA<MultisigNodeUnavailable>()));
    await expectLater(
        store.node(Network.mainnet), throwsA(isA<MultisigNodeUnavailable>()));
  });

  test('without a host, a group on another network than the node is refused',
      () async {
    final store = MultisigStore(root, authorize: _allow);
    await store.saveSettings(const MultisigSettings(
        node: 'http://node:38081/', network: Network.stagenet));
    expect(await store.network(), Network.stagenet);
    expect((await store.node()).uri.host, 'node');
    await expectLater(
        store.node(Network.mainnet), throwsA(isA<MultisigNodeUnavailable>()));
  });

  test('old settings files without the test flag still read', () async {
    final store = MultisigStore(root, authorize: _allow);
    await File('${root.path}/cake_multisig/settings.json')
        .create(recursive: true)
        .then((f) =>
            f.writeAsString('{"node":"http://n:1/","network":"mainnet"}'));
    final settings = await store.settings();
    expect(settings.testNetwork, isFalse);
    expect(settings.network, Network.mainnet);
  });

  test('removing a group deletes its records and leaves the others', () async {
    final store = MultisigStore(root, host: host, authorize: _allow);
    MultisigGroupMeta meta(String id, String name) => MultisigGroupMeta(
          id: id,
          name: name,
          threshold: 2,
          participants: 3,
          me: 1,
          network: Network.mainnet,
          restoreHeight: 1,
          complete: true,
          verified: true,
          commits: {},
        );
    await store.saveMeta(meta('aa11', 'Kept'));
    await store.saveMeta(meta('bb22', 'Removed'));
    final records = File('${root.path}/cake_multisig/groups/bb22/wallet.rec');
    await records.writeAsBytes([1, 2, 3]);

    await store.removeGroup('bb22');

    expect((await store.groups()).map((g) => g.name), ['Kept']);
    expect(await records.exists(), isFalse);
    final left = await Directory('${root.path}/cake_multisig')
        .list()
        .map((e) => e.path.split('/').last)
        .toList();
    expect(left.where((name) => name.startsWith('removed-')), isEmpty);
    // Removing it again is harmless.
    await store.removeGroup('bb22');
  });

  group('joinRunning', () {
    test('synchronous re-entry joins the first task', () async {
      final running = <String, Future<void>>{};
      late Future<void> joined;
      var starts = 0;
      final first = joinRunning(running, 'a', () async {
        starts++;
        joined = joinRunning(running, 'a', () async { starts++; });
      });
      await first;
      expect(identical(first, joined), isTrue);
      expect(starts, 1);
      expect(running, isEmpty);
    });

    test('a synchronous error reaches both waiters and permits retry', () async {
      final running = <String, Future<void>>{};
      final first = joinRunning(running, 'a', () => throw StateError('node'));
      final second = joinRunning(running, 'a', () async {});
      await Future.wait([expectLater(first, throwsStateError), expectLater(second, throwsStateError)]);
      await joinRunning(running, 'a', () async {});
      expect(running, isEmpty);
    });

    test('completes, and a second call joins the running one', () async {
      final running = <String, Future<void>>{};
      var started = 0;
      Future<void> work() async {
        started++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final first = joinRunning(running, 'a', work);
      final second = joinRunning(running, 'a', work);
      expect(identical(first, second), isTrue);
      await first.timeout(const Duration(seconds: 1));
      expect(started, 1);
      expect(running, isEmpty);
      // Once done, the next call starts again.
      await joinRunning(running, 'a', work).timeout(const Duration(seconds: 1));
      expect(started, 2);
    });

    test('a failure reaches every caller and clears the entry', () async {
      final running = <String, Future<void>>{};
      Future<void> fail() async => throw StateError('node');
      await expectLater(joinRunning(running, 'a', fail), throwsStateError);
      expect(running, isEmpty);
    });
  });

  test('a connection check the app refuses stops every node request', () async {
    var allowed = false;
    final store =
        MultisigStore(root, authorize: _allow, checkConnection: () async {
      if (!allowed) throw const MultisigNodeUnavailable('off');
    });
    await store.saveSettings(const MultisigSettings(
        node: 'http://127.0.0.1:1/', network: Network.stagenet));
    await expectLater(
        store.node(Network.stagenet), throwsA(isA<MultisigNodeUnavailable>()));
    allowed = true;
    final node = await store.node(Network.stagenet);
    // Checked again before each request: turned off after the node was
    // chosen, the request is not sent.
    allowed = false;
    final response = await node
        .connect()
        .call(NodeRequest(route: 'get_info', body: Uint8List(0)));
    expect(response.error, contains('off'));
  });
}
