import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart' show NearbyBrand;
import 'package:flutter/widgets.dart';

import '../../cake_multisig.dart';

/// Runs `start` for [key] unless it is already running, in which case the
/// caller gets the running one. The entry is removed when it completes.
///
/// The removal must not return the removed future: `whenComplete` waits for
/// a future its callback returns, and this one would be waiting for itself.
@visibleForTesting
Future<void> joinRunning<K>(
    Map<K, Future<void>> running, K key, Future<void> Function() start) {
  final current = running[key];
  if (current != null) return current;
  // Register before invoking user code, including synchronous callbacks.
  late final Future<void> future;
  future = Future<void>.microtask(start).whenComplete(() {
    if (identical(running[key], future)) running.remove(key);
  });
  running[key] = future;
  return future;
}

/// What the app keeps about one group, besides its sealed secrets. Nothing
/// here is secret: commits are signatures anyone may carry.
class MultisigGroupMeta {
  MultisigGroupMeta({
    required this.id,
    required this.name,
    required this.threshold,
    required this.participants,
    required this.me,
    required this.network,
    required this.restoreHeight,
    required this.complete,
    required this.verified,
    required this.commits,
    Set<String>? published,
    this.backedUp,
  }) : published = published ?? {};

  /// The first 8 bytes of the transcript hash, in hex.
  final String id;
  String name;
  final int threshold, participants, me;
  final Network network;
  final int restoreHeight;

  /// Every other member's commit verified: every member holds its keys, so
  /// the group may show its address and receive funds.
  bool complete;

  /// The user confirmed the fingerprint and the member count in person.
  bool verified;

  /// The other members' commits this device verified.
  Map<int, Uint8List> commits;

  /// Pending proposals (ids in hex) published here or previously observed
  /// in a block. A reorganization can make a confirmed payment pending again.
  final Set<String> published;

  /// When this phone's share was last saved to a backup file (or restored
  /// from one); null if it never was.
  DateTime? backedUp;

  /// Whether the group may receive and send funds.
  bool get usable => complete && verified;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'threshold': threshold,
        'participants': participants,
        'me': me,
        'network': network.name,
        'restoreHeight': restoreHeight,
        'complete': complete,
        'verified': verified,
        'commits': {
          for (final e in commits.entries) '${e.key}': base64.encode(e.value)
        },
        'published': published.toList(),
        if (backedUp != null) 'backedUp': backedUp!.toUtc().toIso8601String(),
      };

  static MultisigGroupMeta fromJson(Map<String, Object?> json) =>
      MultisigGroupMeta(
        id: json['id']! as String,
        name: json['name']! as String,
        threshold: json['threshold']! as int,
        participants: json['participants']! as int,
        me: json['me']! as int,
        network: Network.values.byName(json['network']! as String),
        restoreHeight: json['restoreHeight']! as int,
        complete: json['complete']! as bool,
        verified: json['verified']! as bool,
        commits: {
          for (final e in (json['commits']! as Map).entries)
            int.parse(e.key as String): base64.decode(e.value as String)
        },
        published: {
          for (final id in (json['published'] as List?) ?? const [])
            id as String
        },
        backedUp: DateTime.tryParse(json['backedUp'] as String? ?? ''),
      );
}

/// The group is on this phone already: restoring its backup again would
/// replace the share in use.
class MultisigGroupExists implements Exception {
  const MultisigGroupExists(this.name);

  final String name;

  @override
  String toString() => '"$name" is already on this phone.';
}

/// A node the multisig section talks to.
class MultisigNode {
  const MultisigNode(this.uri, {this.login, this.httpClient, this.guard});

  /// For example `http://127.0.0.1:18081/` (a local node).
  final Uri uri;

  /// For a node that requires a login.
  final NodeLogin? login;

  /// The HTTP client to reach it with; the default is a direct connection.
  final HttpClient Function()? httpClient;

  /// Checked before every request; a request it refuses is not sent (for
  /// example once the user turned on Tor).
  final Future<void> Function()? guard;

  NodeConnection connect() =>
      NodeConnection(uri, httpClient: httpClient, beforeRequest: guard);
}

/// No node can be used; [message] tells the user what to do.
class MultisigNodeUnavailable implements Exception {
  const MultisigNodeUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the app that shows the multisig section supplies: the network, and
/// the node the user chose in the app's own settings (Cake Wallet: Monero
/// Settings, Nodes). With a host, the section has no node settings of its own.
class MultisigHost {
  const MultisigHost({
    required this.network,
    required this.node,
    this.checkDirectConnection,
    this.transport,
  });

  final Network network;

  /// The node to use now, with the HTTP client that reaches it (for example
  /// through Tor); throws [MultisigNodeUnavailable] when none can be.
  final Future<MultisigNode> Function() node;

  /// Throws [MultisigNodeUnavailable] when the app must not connect to a
  /// node right now (for example while Tor is still starting). Checked
  /// before every request, including to the test network's node.
  final Future<void> Function()? checkDirectConnection;

  /// How the test network's node, which the app does not supply, is
  /// reached: an HTTP client factory (for example through Tor), or null for
  /// a direct connection.
  final Future<HttpClient Function()?> Function()? transport;
}

/// The multisig section's own settings.
///
/// Without a [MultisigHost], [node] and [network] are where every group
/// lives. With one, the app's node serves its network, and these hold the
/// beta's test network instead: [testNetwork] creates new groups on stagenet,
/// whose groups always use [node].
class MultisigSettings {
  const MultisigSettings({
    required this.node,
    required this.network,
    this.testNetwork = false,
  });

  /// For example `http://stagenet.xmr-tw.org:38081/`.
  final String node;
  final Network network;
  final bool testNetwork;

  Map<String, Object?> toJson() =>
      {'node': node, 'network': network.name, 'testNetwork': testNetwork};

  static MultisigSettings fromJson(Map<String, Object?> json) =>
      MultisigSettings(
        node: json['node'] as String? ?? '',
        network: Network.values.byName(json['network'] as String? ?? 'mainnet'),
        testNetwork: json['testNetwork'] as bool? ?? false,
      );
}

/// One group, opened: its device keys, group keys and wallet.
class OpenGroup {
  OpenGroup(this.meta, this.device, this.keys, this.wallet);

  final MultisigGroupMeta meta;
  final DeviceKeysHandle device;
  final GroupKeysHandle keys;
  final WalletHandle wallet;

  // Keep the write obligation across a failed sync or a later wallet save.
  bool _publicationDirty = false;
}

/// The groups of this device. Secrets are sealed with the wrapping key the
/// Secure Enclave protects ([MultisigKeystore]). Once opened, groups stay
/// open for the life of the app, as the app keeps its wallet open; the app's
/// own lock protects them, [authorize] guards every signature, and [lock]
/// (the duress wipe) forgets them.
class MultisigStore {
  MultisigStore(
    this.root, {
    required this.authorize,
    this.host,
    this.nearbyBrand,
    this.checkConnection,
  });

  /// Asks the user to confirm a payment the way the app confirms its own
  /// (Cake Wallet: its PIN or biometrics, and 2FA when set). False if they
  /// did not. Asked before this device signs any payment or removes a
  /// group; there is no default, so an app cannot forget it.
  final Future<bool> Function(BuildContext context) authorize;

  /// Throws [MultisigNodeUnavailable] when no node may be reached now (for
  /// example while the user has not allowed it). Checked before every
  /// request, as [MultisigHost.checkDirectConnection] is.
  final Future<void> Function()? checkConnection;

  /// The app's support directory (`getApplicationSupportDirectory()`).
  final Directory root;

  /// The app's node and network; without it, [settings] holds them.
  final MultisigHost? host;

  /// The app's mark and colors in the full-screen nearby experience, as in
  /// its other nearby features (Guardians).
  final NearbyBrand? nearbyBrand;
  WrappingKeyHandle? _key;
  Future<void>? _unlocking;
  int _generation = 0;

  Directory get _base => Directory('${root.path}/cake_multisig');
  Directory get _groups => Directory('${_base.path}/groups');
  File get _settings => File('${_base.path}/settings.json');
  Directory _group(String id) => Directory('${_groups.path}/$id');

  bool get unlocked => _key != null;

  /// Opens the wrapping key, creating it on first use. [reason] is shown
  /// only by a key made by an earlier version, once, as it moves to the
  /// current one.
  Future<void> unlock(String reason) {
    if (_key != null) return Future<void>.value();
    return _unlocking ??= _unlock(reason);
  }

  Future<void> _unlock(String reason) async {
    final generation = _generation;
    try {
      await CakeMultisig.ensureInitialized();
      if (generation != _generation) throw StateError('Store locked');
      final exists = await MultisigKeystore.exists();
      if (generation != _generation) throw StateError('Store locked');
      final key = exists
          ? await MultisigKeystore.unlock(reason)
          : await MultisigKeystore.create();
      if (generation != _generation) {
        key.dispose();
        throw StateError('Store locked');
      }
      _key = key;
    } finally {
      if (generation == _generation) _unlocking = null;
    }
  }

  /// Opens the store with [key] instead of the platform's key, for tests.
  @visibleForTesting
  void unlockWith(WrappingKeyHandle key) => _key = key;

  /// Forgets the open groups and the key, releasing their memory (the
  /// duress wipe). Pages still holding a group can no longer save it.
  void lock() {
    _generation++;
    _unlocking = null;
    _open.values.forEach(_close);
    _open.clear();
    _opening.clear();
    _key?.dispose();
    _key = null;
  }

  WrappingKeyHandle get _unlocked =>
      _key ?? (throw StateError('the multisig store is locked'));

  Future<MultisigSettings> settings() async {
    if (!await _settings.exists()) {
      return const MultisigSettings(node: '', network: Network.mainnet);
    }
    return MultisigSettings.fromJson(
        jsonDecode(await _settings.readAsString()) as Map<String, Object?>);
  }

  /// The network new groups are created on. A group keeps the network it was
  /// created on ([MultisigGroupMeta.network]).
  Future<Network> network() async {
    final settings = await this.settings();
    final host = this.host;
    if (host == null) return settings.network;
    return settings.testNetwork ? Network.stagenet : host.network;
  }

  /// The node for a group on [network] (by default, where new groups are
  /// created). A group only ever talks to a node of its own network.
  Future<MultisigNode> node([Network? network]) async {
    final source = await _node(network);
    return MultisigNode(source.uri,
        login: source.login,
        httpClient: source.httpClient,
        guard: _guardConnection);
  }

  Future<void> _guardConnection() async {
    await host?.checkDirectConnection?.call();
    await checkConnection?.call();
  }

  Future<MultisigNode> _node(Network? network) async {
    network ??= await this.network();
    final host = this.host;
    await _guardConnection();
    if (host != null && network == host.network) return host.node();
    final settings = await this.settings();
    if (host == null && settings.network != network) {
      throw MultisigNodeUnavailable(
          'This group is on ${network.name}, but the node set here is for '
          '${settings.network.name}. Change it with the gear at the top of '
          'the multisig screen.');
    }
    final uri = Uri.tryParse(settings.node);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw MultisigNodeUnavailable(host == null
          ? 'Set the node first, with the gear at the top of the multisig '
              'screen.'
          : 'Set a ${network.name} node first: turn on the test network '
              'with the gear at the top of the multisig screen.');
    }
    return MultisigNode(uri, httpClient: await host?.transport?.call());
  }

  Future<void> saveSettings(MultisigSettings settings) async {
    await _base.create(recursive: true);
    await _write(_settings, utf8.encode(jsonEncode(settings.toJson())));
  }

  Future<List<MultisigGroupMeta>> groups() async {
    if (!await _groups.exists()) return [];
    final result = <MultisigGroupMeta>[];
    await for (final entry in _groups.list()) {
      final meta = File('${entry.path}/meta.json');
      if (entry is Directory && await meta.exists()) {
        result.add(MultisigGroupMeta.fromJson(
            jsonDecode(await meta.readAsString()) as Map<String, Object?>));
      }
    }
    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  /// Stores a group as soon as this device holds its keys, before its commit
  /// leaves: the keys must never exist only in memory once other members
  /// count on them.
  Future<MultisigGroupMeta> saveNew({
    required String name,
    required DeviceKeysHandle device,
    required GroupKeysHandle keys,
    required Network network,
    required int restoreHeight,
  }) async {
    final info = keys.info();
    final id = info.transcriptHash
        .take(8)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final dir = _group(id);
    await dir.create(recursive: true);
    final key = _unlocked;
    await _write(File('${dir.path}/device.rec'),
        await sealDeviceKeys(key: key, device: device));
    await _write(File('${dir.path}/group.rec'),
        await sealGroupKeys(key: key, keys: keys));
    final wallet = await WalletHandle.newInstance(
        keys: keys, restoreHeight: BigInt.from(restoreHeight));
    try {
      await _write(File('${dir.path}/wallet.rec'),
          await sealWallet(key: key, wallet: wallet));
    } finally {
      wallet.dispose();
    }
    final meta = MultisigGroupMeta(
      id: id,
      name: name,
      threshold: info.threshold,
      participants: info.participants,
      me: info.participant,
      network: network,
      restoreHeight: restoreHeight,
      complete: false,
      verified: false,
      commits: {},
    );
    await saveMeta(meta);
    return meta;
  }

  /// Renames a group on this phone only: names are never sent to other
  /// members once the group exists. The name is cleaned as a received one
  /// is ([cleanGroupName]); an empty name keeps the old one. Returns the
  /// name kept.
  Future<String> renameGroup(MultisigGroupMeta meta, String name) async {
    final cleaned = cleanGroupName(name);
    if (cleaned == null || cleaned == meta.name) return meta.name;
    meta.name = cleaned;
    await saveMeta(meta);
    return cleaned;
  }

  /// This phone's share of [group] as a backup file, encrypted with
  /// [passphrase] (see `monero_multisig_core::backup`). The file also holds
  /// what is needed to use the group again: its name, network, restore
  /// height and the members' confirmations. It never holds another
  /// member's share. Call [markBackedUp] once the user kept the file.
  Future<Uint8List> exportBackup(OpenGroup group, String passphrase) {
    final meta = group.meta;
    final details = encodeBackupDetails((
      name: meta.name,
      network: meta.network,
      restoreHeight: meta.restoreHeight,
      verified: meta.verified,
      commits: meta.commits,
    ), group.keys);
    return exportMemberBackup(
        device: group.device,
        keys: group.keys,
        details: details,
        passphrase: passphrase);
  }

  Future<void> markBackedUp(MultisigGroupMeta meta) async {
    meta.backedUp = DateTime.now();
    await saveMeta(meta);
  }

  /// A file name for [meta]'s backup: the group's name, readable in Files.
  static String backupFileName(MultisigGroupMeta meta) {
    final name = meta.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    return '${name.isEmpty ? 'Multisig' : name} - member ${meta.me}.cakemultisig';
  }

  /// Makes this phone the member a backup file belongs to. Its wallet is
  /// scanned again from the group's restore height. Throws
  /// [MultisigGroupExists] if the group is here already, and a
  /// [MultisigError] for a wrong passphrase (`storage`) or a file that is
  /// not a backup (`badInput`).
  ///
  /// A payment this member approved on its old phone and that has not
  /// confirmed is not known here: if one may still be published, finish or
  /// abandon it with the other signers before this member signs again.
  Future<MultisigGroupMeta> restoreBackup(
      Uint8List file, String passphrase) async {
    final key = _unlocked;
    final restored =
        await importMemberBackup(file: file, passphrase: passphrase, key: key);
    final keys = await openGroupKeys(key: key, record: restored.groupRecord);
    try {
      final info = keys.info();
      final id = info.transcriptHash
          .take(8)
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      final details = decodeBackupDetails(restored.details, keys);
      final network = details.network;
      final restoreHeight = details.restoreHeight;
      final name = details.name;
      final dir = _group(id);
      if (await File('${dir.path}/meta.json').exists()) {
        throw MultisigGroupExists(
            (await groups()).where((g) => g.id == id).firstOrNull?.name ??
                name);
      }
      final commits = details.commits;
      await dir.create(recursive: true);
      await _write(File('${dir.path}/device.rec'), restored.deviceRecord);
      await _write(File('${dir.path}/group.rec'), restored.groupRecord);
      final wallet = await WalletHandle.newInstance(
          keys: keys, restoreHeight: BigInt.from(restoreHeight));
      try {
        await _write(File('${dir.path}/wallet.rec'),
            await sealWallet(key: key, wallet: wallet));
      } finally {
        wallet.dispose();
      }
      final meta = MultisigGroupMeta(
        id: id,
        name: name,
        threshold: info.threshold,
        participants: info.participants,
        me: info.participant,
        network: network,
        restoreHeight: restoreHeight,
        complete: isGroupComplete(keys, commits),
        verified: details.verified,
        commits: commits,
        backedUp: DateTime.now(),
      );
      await saveMeta(meta);
      return meta;
    } finally {
      keys.dispose();
    }
  }

  /// Records payments another member saw ([exchangeSpends]), each checked
  /// against the chain through the group's node. Waits for a running sync.
  Future<LearnReport> learnSpends(
      OpenGroup group, List<Uint8List> records) async {
    if (records.isEmpty) {
      return const LearnReport(learned: 0, watching: 0, known: 0, refused: 0);
    }
    Future<LearnReport> once() async {
      await _syncs[group]?.then((_) {}, onError: (Object _) {});
      _checkOpen(group);
      final source = await node(group.meta.network);
      _checkOpen(group);
      final connection = source.connect();
      try {
        return await group.wallet.learnSpends(
            records: records, node: connection.call, login: source.login);
      } finally {
        connection.close();
      }
    }

    LearnReport report;
    try {
      report = await once();
    } on MultisigError catch (e) {
      // A sync or a signature changed the wallet meanwhile: once more.
      if (e.kind != ErrorKind.wrongState) rethrow;
      report = await once();
    }
    await saveWallet(group);
    return report;
  }

  Future<void> saveMeta(MultisigGroupMeta meta) async {
    final dir = _group(meta.id);
    await dir.create(recursive: true);
    await _write(
        File('${dir.path}/meta.json'), utf8.encode(jsonEncode(meta.toJson())));
  }

  final Map<String, OpenGroup> _open = {};
  final Map<String, Future<OpenGroup>> _opening = {};

  /// The group, if it is open.
  OpenGroup? opened(String id) => _open[id];

  /// The group's one open instance: every page shares it, so no two
  /// instances of a wallet ever sync or save over each other.
  Future<OpenGroup> open(MultisigGroupMeta meta) {
    final current = _open[meta.id];
    if (current != null) return Future.value(current);
    final generation = _generation;
    return _opening[meta.id] ??= _openRecords(meta).then((group) {
      if (generation != _generation) {
        _close(group);
        throw StateError('Store locked');
      }
      _open[meta.id] = group;
      return group;
    }).whenComplete(() {
      if (generation == _generation) _opening.remove(meta.id);
    });
  }

  Future<OpenGroup> _openRecords(MultisigGroupMeta meta) async {
    final key = _unlocked;
    final dir = _group(meta.id);
    // A rename already submitted before lock may still be in progress.
    await _writes['${dir.path}/wallet.rec']
        ?.then((_) {}, onError: (Object _) {});
    if (!identical(key, _key)) throw StateError('Store locked');
    final device = await openDeviceKeys(
        key: key, record: await File('${dir.path}/device.rec').readAsBytes());
    GroupKeysHandle? keys;
    try {
      keys = await openGroupKeys(
          key: key, record: await File('${dir.path}/group.rec').readAsBytes());
      final wallet = await openWallet(
          key: key,
          keys: keys,
          record: await File('${dir.path}/wallet.rec').readAsBytes());
      return OpenGroup(meta, device, keys, wallet);
    } catch (_) {
      keys?.dispose();
      device.dispose();
      rethrow;
    }
  }

  /// Whether the user confirmed signing a payment (see [authorize]).
  Future<bool> authorizePayment(BuildContext context) => authorize(context);

  /// Removes a group from this device: its open instance and its records.
  /// It first waits for the group's running sync and writes. The
  /// caller checks first that the group holds nothing ([whyGroupMustStay])
  /// and that the user confirmed ([confirmRemoveGroup]).
  Future<void> removeGroup(String id) async {
    // A group still opening is let open, then closed with the rest.
    await _opening[id]?.then((_) {}, onError: (Object _) {});
    final group = _open.remove(id);
    await _syncs[group]?.then((_) {}, onError: (Object _) {});
    final dir = _group(id);
    await Future.wait([
      for (final write in _writes.entries)
        if (write.key.startsWith('${dir.path}/'))
          write.value.then((_) {}, onError: (Object _) {}),
    ]);
    if (group != null) _close(group);
    if (!await dir.exists()) return;
    // Moved out of the groups first, in one step: a crash part way through
    // the delete never leaves a half group that looks like a group.
    final removed = Directory('${_base.path}/removed-$id');
    if (await removed.exists()) await removed.delete(recursive: true);
    await dir.rename(removed.path);
    await removed.delete(recursive: true);
  }

  static void _close(OpenGroup group) {
    group.wallet.dispose();
    group.keys.dispose();
    group.device.dispose();
  }

  final Map<Network, Future<void>> _warming = {};

  /// Downloads what choosing decoys needs (the RingCT output distribution)
  /// for [network], so that preparing a payment is quick. A call while one
  /// runs waits for it. Kept by the Rust core for the life of the app; a
  /// later call only fetches the blocks since.
  Future<void> warmDecoysFor(Network network) =>
      joinRunning(_warming, network, () => _warmDecoys(network));

  /// Keeps decoy-selection data on disk between sessions (set once).
  late final bool _decoyCacheSet = () {
    setDecoyCacheDirectory(path: '${_base.path}/cache');
    return true;
  }();

  Future<void> _warmDecoys(Network network) async {
    _decoyCacheSet;
    final source = await node(network);
    final connection = source.connect();
    try {
      await warmDecoys(
          node: connection.call, login: source.login, network: network);
    } finally {
      connection.close();
    }
  }

  /// A sync that takes longer than this is reported as failed; it may still
  /// finish in the background, and the next sync waits for it.
  static const syncLimit = Duration(minutes: 2);

  /// A reopened group has a new native wallet, even when its ID is unchanged.
  final Map<OpenGroup, Future<void>> _syncs = {};

  void _checkOpen(OpenGroup group) {
    if (!identical(_open[group.meta.id], group)) {
      throw StateError('Group is locked or removed');
    }
  }

  String _proposalId(List<int> id) =>
      id.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  /// Brings a group's wallet up to its node's chain and saves it. A wallet
  /// runs one sync at a time: a call made while one runs waits for it
  /// instead of starting another.
  Future<void> syncGroup(OpenGroup group) {
    return joinRunning(_syncs, group, () => _syncGroup(group));
  }

  Future<void> _syncGroup(OpenGroup group) async {
    _checkOpen(group);
    final source = await node(group.meta.network);
    _checkOpen(group);
    // On rollback the native wallet removes the corresponding sent records.
    // Capture them before syncing, including spends learned from a peer.
    final confirmed = group.wallet.sent();
    final connection = source.connect();
    final SyncReport report;
    try {
      report =
          await group.wallet.sync_(node: connection.call, login: source.login);
    } finally {
      connection.close();
    }
    _checkOpen(group);
    final meta = group.meta;
    if (report.rolledBack > BigInt.zero) {
      final pending = {
        for (final p in group.wallet.pending()) _proposalId(p.id)
      };
      for (final tx in confirmed) {
        final id = _proposalId(tx.proposalId);
        if (pending.contains(id) && meta.published.add(id)) {
          group._publicationDirty = true;
        }
      }
    }
    await saveWallet(group);
    // Remove obsolete markers only after committing the scanned wallet.
    _checkOpen(group);
    if (meta.published.isEmpty) return;
    final pending = {for (final p in group.wallet.pending()) _proposalId(p.id)};
    if (meta.published.any((p) => !pending.contains(p))) {
      meta.published.removeWhere((p) => !pending.contains(p));
      await saveMeta(meta);
    }
  }

  /// Each signer must commit its pending inputs before the first signing
  /// message and recheck the original group instance after a lock or removal.
  SigningPersistence signingPersistence(OpenGroup group) {
    void checkActive() {
      if (!identical(_open[group.meta.id], group) || !group.meta.usable) {
        throw StateError('Group is locked, removed or unverified');
      }
    }

    return SigningPersistence(
      checkActive: checkActive,
      save: () {
        checkActive();
        return saveWallet(group);
      },
    );
  }

  /// Recheck the live state after the owner has confirmed the release.
  /// A payment observed on chain must stay reserved if its block disappears.
  Future<bool> releaseUnpublished(OpenGroup group, Uint8List id) async {
    _checkOpen(group);
    if (_syncs.containsKey(group) ||
        group.meta.published.contains(_proposalId(id)) ||
        !group.wallet.pending().any((p) => constantTimeEqual(p.id, id))) {
      return false;
    }
    if (!await group.wallet.forgetProposal(proposalId: id)) return false;
    await saveWallet(group);
    return true;
  }

  Future<void> saveWallet(OpenGroup group) async {
    _checkOpen(group);
    final key = _unlocked;
    // Sealed in turn with the other writes, so the newest state is the one
    // written last.
    await _writeWith(File('${_group(group.meta.id).path}/wallet.rec'),
        () async {
      _checkOpen(group);
      if (group._publicationDirty) {
        // A restored pending payment must already be marked as published
        // when it first becomes visible to a newly opened wallet.
        await saveMeta(group.meta);
        _checkOpen(group);
        group._publicationDirty = false;
      }
      return sealWallet(key: key, wallet: group.wallet);
    });
  }

  Future<void> _write(File file, List<int> bytes) =>
      _writeWith(file, () async => bytes);

  final Map<String, Future<void>> _writes = {};
  var _writeCount = 0;

  /// Writes one file at a time, each through its own temporary file and a
  /// rename, so a crash never leaves a half-written record and two writes
  /// never mix.
  Future<void> _writeWith(File file, Future<List<int>> Function() bytes) {
    final previous = _writes[file.path] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) async {
      final temporary = File('${file.path}.${_writeCount++}.tmp');
      await temporary.writeAsBytes(await bytes(), flush: true);
      await temporary.rename(file.path);
    });
    _writes[file.path] = next;
    return next.whenComplete(() {
      if (identical(_writes[file.path], next)) _writes.remove(file.path);
    });
  }
}

/// The number of blocks on the node's chain, for a new group's restore
/// height. Asked through the same transport as the wallet, so a node with a
/// login is asked with it.
Future<int> chainHeight(MultisigNode source) async {
  final node = source.connect();
  try {
    final height = await nodeChainHeight(node: node.call, login: source.login);
    if (!height.isValidInt) {
      throw const MultisigNodeUnavailable(
          'The node reported an impossible height.');
    }
    return height.toInt();
  } finally {
    node.close();
  }
}

/// Atomic units (1 XMR = 10^12) as an exact decimal string.
String formatXmr(BigInt atomic) {
  final negative = atomic.isNegative;
  final digits = atomic.abs().toString().padLeft(13, '0');
  final whole = digits.substring(0, digits.length - 12);
  var fraction =
      digits.substring(digits.length - 12).replaceAll(RegExp(r'0+$'), '');
  if (fraction.isEmpty) fraction = '0';
  return '${negative ? '-' : ''}$whole.$fraction';
}

/// An exact decimal XMR amount in atomic units, or null if it is not one.
BigInt? parseXmr(String text) {
  final match = RegExp(r'^(\d+)(?:[.,](\d{1,12}))?$').firstMatch(text.trim());
  if (match == null) return null;
  final fraction = (match.group(2) ?? '').padRight(12, '0');
  return BigInt.parse(match.group(1)!) * BigInt.from(10).pow(12) +
      BigInt.parse(fraction.isEmpty ? '0' : fraction);
}
