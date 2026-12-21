import 'dart:async';

import 'package:flutter/material.dart';

import '../../cake_multisig.dart';
import 'store.dart';
import 'ui/common.dart';
import 'ui/create_page.dart';
import 'ui/group_page.dart';
import 'ui/home_page.dart';
import 'ui/remove_group.dart';
import 'ui/share_pages.dart';
import 'ui/sign_pages.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Blocks before a received output can be spent.
const _spendableAge = 10;

/// A group's balance as the main screen shows it.
class MultisigBalance {
  const MultisigBalance({
    required this.total,
    required this.spendable,
    required this.reserved,
    required this.locked,
    this.blocksToUnlock,
  });

  final BigInt total, spendable, reserved;

  /// Received but not spendable yet (fewer than 10 confirmations).
  final BigInt locked;

  /// Blocks until all of [locked] is spendable, when known.
  final int? blocksToUnlock;
}

/// One line of a group's history. A payment and its change are one line:
/// change is never shown as money received.
class MultisigActivity {
  const MultisigActivity({
    required this.incoming,
    required this.amount,
    required this.block,
    required this.transaction,
    this.fee,
    this.confirmations,
  });

  final bool incoming;
  final BigInt amount;
  final BigInt? fee;
  final BigInt block;
  final String transaction;
  final int? confirmations;
}

/// Where a group's sync is, for the app's own sync indicator.
enum MultisigSyncPhase {
  /// Reaching the node.
  connecting,

  /// Scanning blocks: see [MultisigSyncState.blocksLeft].
  syncing,

  /// Up to the node's tip.
  synced,

  /// The last sync failed.
  failed,

  /// It did not finish in [MultisigDashboard.syncLimit].
  timedOut,
}

class MultisigSyncState {
  const MultisigSyncState(this.phase,
      {this.blocksLeft, this.progress = 0, this.error, this.at});

  final MultisigSyncPhase phase;

  /// Blocks still to scan, while [MultisigSyncPhase.syncing].
  final int? blocksLeft;

  /// From 0 to 1, while [MultisigSyncPhase.syncing].
  final double progress;

  /// Why it failed.
  final String? error;

  /// When it reached [phase] (for "Synced" shown a moment).
  final DateTime? at;
}

/// The multisig groups on this phone, for an app's main screen: one is
/// selected, and the screen's actions (send, receive, sign) act on it.
///
/// Group names and sizes are readable at once; balances and history need
/// [unlock] (no prompt: the app's own lock protects the groups). Groups
/// stay open in the store, as the app keeps its wallet open, so a new
/// dashboard finds them open.
class MultisigDashboard extends ChangeNotifier {
  MultisigDashboard(this.store);

  final MultisigStore store;

  List<MultisigGroupMeta> _groups = const [];
  String? _selectedId;
  final Set<String> _syncing = {};
  final Set<Network> _warmed = {};
  final Map<String, String> _errors = {};
  final Map<String, DateTime> _syncedAt = {};
  final Map<String, MultisigSyncState> _syncState = {};
  Timer? _autoSync;
  String? _error;
  bool _unlocking = false;
  bool _disposed = false;

  List<MultisigGroupMeta> get groups => _groups;
  bool get unlocked => store.unlocked;
  bool get unlocking => _unlocking;

  /// Why unlocking or loading failed, if it did.
  String? get error => _error;

  MultisigGroupMeta? get selected =>
      _groups.where((g) => g.id == _selectedId).firstOrNull ??
      _groups.firstOrNull;

  OpenGroup? get selectedGroup =>
      selected == null ? null : store.opened(selected!.id);

  /// The group, if it is open (unlocked and readable).
  OpenGroup? openOf(String id) => store.opened(id);

  bool isSyncing(String id) => _syncing.contains(id);

  /// When the group last finished a sync in this session.
  DateTime? syncedAt(String id) => _syncedAt[id];

  /// The group's sync, as the app shows it; null before the first sync.
  MultisigSyncState? syncStateOf(String id) => _syncState[id];

  /// How often the selected group syncs while the screen is shown, as the
  /// app's own wallets keep syncing.
  static const autoSyncEvery = Duration(seconds: 30);

  /// Keeps the selected group synced until [stopAutoSync].
  void startAutoSync() {
    _autoSync ??= Timer.periodic(autoSyncEvery, (_) {
      final id = selected?.id;
      if (unlocked && id != null) sync(id);
    });
  }

  void stopAutoSync() {
    _autoSync?.cancel();
    _autoSync = null;
  }

  /// See [MultisigStore.syncLimit].
  static const syncLimit = MultisigStore.syncLimit;
  String? errorFor(String id) => _errors[id];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    stopAutoSync();
    _disposed = true;
    super.dispose();
  }

  /// Reads the groups' names and sizes. Needs no unlock.
  Future<void> load() async {
    try {
      _groups = await store.groups();
      _error = null;
    } catch (e) {
      _error = describeError(e);
    }
    _notify();
  }

  /// Opens the groups (system prompt) and syncs the selected one.
  Future<void> unlock() async {
    if (_unlocking) return;
    _unlocking = true;
    _error = null;
    _notify();
    try {
      await store.unlock('Open your multisig groups');
      await load();
      await _openAll();
    } catch (e) {
      _error = describeError(e);
    } finally {
      _unlocking = false;
      _notify();
    }
    // The sync runs on its own: whatever waited for the unlock goes on.
    final id = selected?.id;
    if (id != null && unlocked) unawaited(sync(id));
  }

  Future<void> _openAll() async {
    for (final meta in _groups) {
      try {
        await store.open(meta);
        _errors.remove(meta.id);
      } catch (e) {
        _errors[meta.id] = describeError(e);
      }
    }
  }

  /// Selects a group, and syncs it if it was not synced in the last minute.
  void select(String id) {
    _selectedId = id;
    _notify();
    final last = _syncedAt[id];
    if (unlocked &&
        (last == null || DateTime.now().difference(last) > autoSyncEvery)) {
      sync(id);
    }
  }

  /// Brings a group (by default the selected one) up to its node's chain.
  Future<void> sync([String? id]) async {
    id ??= selected?.id;
    final group = id == null ? null : store.opened(id);
    if (id == null || group == null || _syncing.contains(id)) return;
    _syncing.add(id);
    // A sync that finds nothing new stays quiet: "Synced" shows only after
    // blocks were scanned or the last sync failed.
    final before = _syncState[id]?.phase;
    final quiet = before == MultisigSyncPhase.synced;
    if (!quiet) {
      _syncState[id] = const MultisigSyncState(MultisigSyncPhase.connecting);
    }
    int? firstScanned;
    final poll = Timer.periodic(const Duration(milliseconds: 400), (_) {
      final progress = group.wallet.syncProgress();
      if (progress == null) return;
      final scanned = progress.scanned.toInt();
      final tip = progress.tip.toInt();
      firstScanned ??= scanned;
      final left = tip - scanned;
      if (left <= 0 && quiet) return;
      final total = tip - firstScanned!;
      final state = MultisigSyncState(MultisigSyncPhase.syncing,
          blocksLeft: left < 1 ? 1 : left,
          progress: total <= 0 ? 1 : (scanned - firstScanned!) / total);
      final current = _syncState[group.meta.id];
      if (current?.phase != state.phase ||
          current?.blocksLeft != state.blocksLeft) {
        _syncState[group.meta.id] = state;
        _notify();
      }
    });
    _notify();
    try {
      await _syncOnce(group);
      // Ahead of any payment, once per session and network, whatever the
      // balance: what the node sees must not depend on it.
      if (group.meta.usable && _warmed.add(group.meta.network)) {
        unawaited(store.warmDecoysFor(group.meta.network).catchError((_) {
          _warmed.remove(group.meta.network);
        }));
      }
      _errors.remove(id);
      _syncedAt[id] = DateTime.now();
      if (!quiet || _syncState[id]?.phase != MultisigSyncPhase.synced) {
        _syncState[id] =
            MultisigSyncState(MultisigSyncPhase.synced, at: DateTime.now());
      }
    } catch (e) {
      _errors[id] = 'Sync: ${describeError(e)}';
      _syncState[id] = MultisigSyncState(
          e is TimeoutException
              ? MultisigSyncPhase.timedOut
              : MultisigSyncPhase.failed,
          error: describeError(e),
          at: DateTime.now());
    } finally {
      poll.cancel();
      _syncing.remove(id);
      _notify();
      // "Synced" shows for a moment, then the card's usual line returns.
      Timer(syncedNotice, _notify);
    }
  }

  /// A sync, again once if a signature changed the wallet while it ran (the
  /// core then discards it rather than overwrite the change).
  Future<void> _syncOnce(OpenGroup group) async {
    try {
      await store.syncGroup(group).timeout(syncLimit);
    } on MultisigError catch (e) {
      if (e.kind != ErrorKind.wrongState) rethrow;
      await store.syncGroup(group).timeout(syncLimit);
    }
  }

  /// How long a card says "Synced" after a sync.
  static const syncedNotice = Duration(seconds: 3);

  /// The group's address, once every member confirmed and checked it.
  String? addressOf(OpenGroup group) => group.meta.usable
      ? groupAddress(keys: group.keys, network: group.meta.network)
      : null;

  MultisigBalance balanceOf(OpenGroup group) {
    final balance = group.wallet.balance();
    var locked = balance.total - balance.unlocked - balance.reserved;
    if (locked.isNegative) locked = BigInt.zero;
    int? blocks;
    final height = group.wallet.height();
    if (locked > BigInt.zero && height != null) {
      for (final output in group.wallet.received()) {
        if (output.spentIn != null || output.burned) continue;
        final left =
            (output.block + BigInt.from(_spendableAge) - height).toInt();
        if (left > 0 && (blocks == null || left > blocks)) blocks = left;
      }
    }
    return MultisigBalance(
      total: balance.total,
      spendable: balance.unlocked,
      reserved: balance.reserved,
      locked: locked,
      blocksToUnlock: blocks,
    );
  }

  /// Payments sent (with their fee) and money received, newest first.
  /// Change is part of the payment it came from, so it is left out.
  List<MultisigActivity> activityOf(OpenGroup group) {
    final height = group.wallet.height();
    int? confirmations(BigInt block) =>
        height == null ? null : (height - block).toInt() + 1;
    final lines = [
      for (final sent in group.wallet.sent())
        MultisigActivity(
          incoming: false,
          amount: sent.payments,
          fee: sent.fee,
          block: sent.block,
          transaction: _hex(sent.transaction),
          confirmations: confirmations(sent.block),
        ),
      for (final received in group.wallet.received())
        if (!received.change)
          MultisigActivity(
            incoming: true,
            amount: received.amount,
            block: received.block,
            transaction: _hex(received.transaction),
            confirmations: confirmations(received.block),
          ),
    ];
    lines.sort((a, b) => b.block.compareTo(a.block));
    return lines;
  }

  List<PendingProposal> pendingOf(OpenGroup group) => group.wallet.pending();

  bool isPublished(OpenGroup group, PendingProposal proposal) =>
      group.meta.published.contains(_hex(proposal.id));

  Future<void> send(BuildContext context) async {
    final group = selectedGroup;
    if (group == null || !await _usable(context, group)) return;
    if (!context.mounted) return;
    await pushMultisigPage<void>(context, SendPage(store: store, group: group));
    _notify();
    await sync(group.meta.id);
  }

  Future<void> sign(BuildContext context) async {
    final group = selectedGroup;
    if (group == null || !await _usable(context, group)) return;
    if (!context.mounted) return;
    await signAsMember(context, store, group);
    _notify();
    await sync(group.meta.id);
  }

  /// Members, checks, pending payments and full history of the selected
  /// group.
  Future<void> details(BuildContext context) async {
    final group = selectedGroup;
    if (group == null) return;
    await pushMultisigPage<void>(
        context, GroupPage(store: store, meta: group.meta, group: group));
    await load();
  }

  Future<void> create(BuildContext context) async {
    if (!await _unlockFor(context)) return;
    if (!context.mounted) return;
    final id =
        await pushMultisigPage<String>(context, CreateGroupPage(store: store));
    await _afterNew(id);
  }

  Future<void> join(BuildContext context) async {
    if (!await _unlockFor(context)) return;
    if (!context.mounted) return;
    final id = await joinGroup(context, store);
    await _afterNew(id);
  }

  /// Restores a group from a backup file and selects it.
  Future<void> restore(BuildContext context) async {
    if (!await _unlockFor(context)) return;
    if (!context.mounted) return;
    final id = await restoreFromBackup(context, store);
    await _afterNew(id);
    if (id != null) unawaited(sync(id));
  }

  /// Backs up this phone's share of the selected group to a file.
  Future<void> backup(BuildContext context) async {
    final group = selectedGroup;
    if (group == null) return;
    await backUpShare(context, store, group);
    _notify();
  }

  /// Renames the selected group on this phone.
  Future<void> rename(BuildContext context) async {
    final meta = selected;
    if (meta == null) return;
    if (await renameGroup(context, store, meta)) await load();
  }

  /// Learns, from another member, the selected group's payments this phone
  /// did not take part in.
  Future<void> updateWithMember(BuildContext context) async {
    final group = selectedGroup;
    if (group == null || !await _usable(context, group)) return;
    if (!context.mounted) return;
    await multisigUpdateWithMember(context, store, group);
    _notify();
    await sync(group.meta.id);
  }

  /// Removes the selected group from this phone, once a sync shows it holds
  /// nothing and the user confirmed (see [confirmRemoveGroup]).
  Future<void> remove(BuildContext context) async {
    final meta = selected;
    if (meta == null || !await _unlockFor(context)) return;
    final group = store.opened(meta.id);
    if (group == null) {
      if (context.mounted) await showMessage(context, errorFor(meta.id) ?? '');
      return;
    }
    // Shown as any sync is; then the store's own, which waits for a running
    // one, so the balance checked is the chain's as of now.
    await sync(meta.id);
    String? problem;
    try {
      await store.syncGroup(group).timeout(syncLimit);
      problem = whyGroupMustStay(group);
    } catch (e) {
      problem = "This group's balance could not be checked: "
          '${describeError(e)}';
    }
    if (!context.mounted) return;
    if (problem != null) {
      await showMessage(context, problem);
      return;
    }
    if (!await confirmRemoveGroup(context, store, meta)) return;
    _syncState.remove(meta.id);
    _syncedAt.remove(meta.id);
    _errors.remove(meta.id);
    if (_selectedId == meta.id) _selectedId = null;
    await load();
  }

  Future<void> settings(BuildContext context) async {
    await showMultisigSettings(context, store);
    _notify();
  }

  Future<bool> _unlockFor(BuildContext context) async {
    if (unlocked) return true;
    await unlock();
    if (!unlocked && context.mounted && _error != null) {
      await showMessage(context, _error!);
    }
    return unlocked;
  }

  Future<bool> _usable(BuildContext context, OpenGroup group) async {
    if (group.meta.usable) return true;
    await showMessage(
        context,
        group.meta.complete
            ? 'Check this group in person first: open the group details and '
                'compare the symbols.'
            : 'Not every member confirmed this group yet. Open the group '
                'details to exchange confirmations.');
    return false;
  }

  Future<void> _afterNew(String? id) async {
    await load();
    if (id == null) return;
    await _openAll();
    _selectedId = id;
    _notify();
  }
}
