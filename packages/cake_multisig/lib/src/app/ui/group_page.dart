import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/material.dart';

import '../../../cake_multisig.dart';
import '../store.dart';
import 'common.dart';
import 'remove_group.dart';
import 'share_pages.dart';
import 'sign_pages.dart';
import 'verify_page.dart';

String _hex(List<int> bytes, [int n = 8]) =>
    bytes.take(n).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// One group: its address and balance once it is usable, what still needs
/// doing before that, members, pending proposals and history.
class GroupPage extends StatefulWidget {
  const GroupPage(
      {super.key, required this.store, required this.meta, this.group});

  final MultisigStore store;
  final MultisigGroupMeta meta;

  /// The group, if the caller has it open already. A wallet must have one
  /// open instance: a second one would overwrite the first one's changes.
  final OpenGroup? group;

  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  OpenGroup? _group;
  String? _error;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final group = widget.group ?? await widget.store.open(widget.meta);
      if (!mounted) return;
      setState(() => _group = group);
      await _sync();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _sync() async {
    final group = _group;
    if (group == null || _syncing) return;
    setState(() => _syncing = true);
    try {
      await widget.store.syncGroup(group).timeout(MultisigStore.syncLimit,
          onTimeout: () => throw const MultisigNodeUnavailable(
              'The node did not answer in time.'));
      _error = null;
    } catch (e) {
      _error = 'Sync: ${describeError(e)}';
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.meta.name),
        actions: [
          IconButton(
              tooltip: 'Rename',
              onPressed: () async {
                if (await renameGroup(context, widget.store, widget.meta) &&
                    mounted) {
                  setState(() {});
                }
              },
              icon: const Icon(Icons.edit_outlined)),
          IconButton(
              tooltip: 'Sync',
              onPressed: _syncing ? null : _sync,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      body: group == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!))
          : RefreshIndicator(onRefresh: _sync, child: _body(group)),
    );
  }

  Widget _body(OpenGroup group) {
    final meta = group.meta;
    final balance = group.wallet.balance();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
            '${meta.threshold} of ${meta.participants} · you are member ${meta.me}'),
        if (_syncing) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        if (!meta.complete) _incompleteCard(group),
        if (meta.complete && !meta.verified) _unverifiedCard(group),
        if (meta.usable && meta.backedUp == null) _backupCard(group),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${formatXmr(balance.total)} XMR',
                    style: const TextStyle(
                        fontSize: 28, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                    'Spendable ${formatXmr(balance.unlocked)} · '
                    'reserved ${formatXmr(balance.reserved)}',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 12),
                if (meta.usable)
                  CopyableText(
                      groupAddress(keys: group.keys, network: meta.network))
                else
                  const Text(
                      'The address is shown once the group is complete and checked.'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        WideButton(
          label: 'Send',
          icon: Icons.send,
          onPressed: meta.usable ? () => _send(group) : null,
        ),
        const SizedBox(height: 12),
        WideButton(
          label: 'Sign a payment',
          icon: Icons.draw,
          primary: false,
          onPressed: meta.usable ? () => _sign(group) : null,
        ),
        _pendingSection(group),
        const SizedBox(height: 16),
        Text('Members', style: Theme.of(context).textTheme.titleMedium),
        for (var i = 1; i <= meta.participants; i++)
          ListTile(
            dense: true,
            leading: Icon(i == meta.me ? Icons.phone_iphone : Icons.person),
            title: Text('Member $i${i == meta.me ? ' (this phone)' : ''}'),
            subtitle: Text(memberFingerprint(group.keys.roster(), i)),
          ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Icon(meta.backedUp == null
              ? Icons.warning_amber_rounded
              : Icons.verified_user_outlined),
          title: Text(meta.backedUp == null
              ? 'This phone\'s share is not backed up'
              : 'This phone\'s share was backed up on '
                  '${MaterialLocalizations.of(context).formatMediumDate(meta.backedUp!)}'),
          trailing: TextButton(
            onPressed: () => _backUp(group),
            child: Text(meta.backedUp == null ? 'Back up' : 'Back up again'),
          ),
        ),
        const SizedBox(height: 16),
        Text('History', style: Theme.of(context).textTheme.titleMedium),
        Text(
            'Payments made without this phone appear once you update with a '
            'member who took part.',
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: meta.usable ? () => _update(group) : null,
            icon: const Icon(Icons.sync_alt),
            label: const Text('Update with a member'),
          ),
        ),
        for (final sent in group.wallet.sent().reversed)
          ListTile(
            dense: true,
            leading: const Icon(Icons.north_east),
            title: Text('-${formatXmr(sent.payments + sent.fee)} XMR'),
            subtitle: Text('block ${sent.block} · ${_hex(sent.transaction)}…'),
          ),
        for (final received in group.wallet.received().reversed)
          ListTile(
            dense: true,
            leading: Icon(received.change ? Icons.undo : Icons.south_west),
            title: Text('${received.change ? 'change ' : ''}'
                '+${formatXmr(received.amount)} XMR'),
            subtitle: Text('block ${received.block}'
                '${received.spentIn != null ? ' · spent' : ''}'
                '${received.burned ? ' · not spendable (duplicate key)' : ''}'),
          ),
        const SizedBox(height: 24),
        TextButton.icon(
          onPressed: _syncing ? null : () => _remove(group),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Remove from this phone'),
          style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error),
        ),
      ],
    );
  }

  /// Only once a sync just now shows the group holds nothing.
  Future<void> _remove(OpenGroup group) async {
    await _sync();
    if (!mounted) return;
    final problem = _error != null
        ? "This group's balance could not be checked. $_error"
        : whyGroupMustStay(group);
    if (problem != null) {
      await showMessage(context, problem);
      return;
    }
    if (await confirmRemoveGroup(context, widget.store, group.meta) &&
        mounted) {
      Navigator.of(context).pop();
    }
  }

  Widget _incompleteCard(OpenGroup group) => Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  'Not every member confirmed this group yet. Do not send funds '
                  'to it. Meet a member who has it complete and exchange '
                  'confirmations.',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer)),
              const SizedBox(height: 16),
              WideButton(
                  label: 'Start exchange',
                  onPressed: () => _complete(group, NearbyRole.initiator)),
              const SizedBox(height: 12),
              WideButton(
                  label: 'Join exchange',
                  primary: false,
                  onPressed: () => _complete(group, NearbyRole.responder)),
            ],
          ),
        ),
      );

  Widget _unverifiedCard(OpenGroup group) => Card(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: ListTile(
          textColor: Theme.of(context).colorScheme.onSecondaryContainer,
          iconColor: Theme.of(context).colorScheme.onSecondaryContainer,
          title: const Text('Check the group in person'),
          subtitle: const Text(
              'Compare the symbols and count the phones before using it.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final checked = await pushMultisigPage<bool>(
                context, VerifyGroupPage(store: widget.store, group: group));
            if (mounted) setState(() {});
            if (checked == true && mounted) {
              await offerBackup(context, widget.store, group);
              if (mounted) setState(() {});
            }
          },
        ),
      );

  Widget _backupCard(OpenGroup group) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'This phone\'s share is not backed up. If this phone is lost '
                'or erased, its share is lost'
                '${group.meta.threshold == group.meta.participants ? ', and '
                    'with it the funds: every member must sign' : ''}.',
                style: TextStyle(color: scheme.onErrorContainer)),
            const SizedBox(height: 12),
            WideButton(
                label: 'Back up this phone\'s share',
                icon: Icons.save_alt,
                onPressed: () => _backUp(group)),
          ],
        ),
      ),
    );
  }

  Future<void> _backUp(OpenGroup group) async {
    await backUpShare(context, widget.store, group);
    if (mounted) setState(() {});
  }

  Future<void> _update(OpenGroup group) async {
    await multisigUpdateWithMember(context, widget.store, group);
    if (mounted) setState(() {});
  }

  Widget _pendingSection(OpenGroup group) {
    final pending = group.wallet.pending();
    if (pending.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Pending payments',
              style: Theme.of(context).textTheme.titleMedium),
          Text(pending.every(
                  (p) => group.meta.published.contains(_hex(p.id, p.id.length)))
              ? 'Sent, waiting for a block to include them.'
              : 'Some may still be published. A new payment replaces them, '
                  'so only one of them can ever go through.'),
          for (final p in pending)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                  '${formatXmr(p.payments)} XMR + fee ${formatXmr(p.fee)}'),
              subtitle: Text(
                  group.meta.published.contains(_hex(p.id, p.id.length))
                      ? 'Published, waiting for a block'
                      : 'Signed or being signed: may still be published'),
              trailing: group.meta.published.contains(_hex(p.id, p.id.length))
                  ? const Icon(Icons.schedule)
                  : TextButton(
                      onPressed: () => _release(group, p),
                      child: const Text('Release'),
                    ),
            ),
        ],
      ),
    );
  }

  Future<void> _release(OpenGroup group, PendingProposal p) async {
    if (!await confirm(
        context,
        'Release this payment?',
        'Only release it if you are sure it can never be published: for '
            'example, your signature never left this phone. If it was signed, '
            'it may still go through, and a later payment could then pay '
            'twice.',
        yes: 'Release')) {
      return;
    }
    if (!mounted) return;
    try {
      final released = await widget.store.releaseUnpublished(group, p.id);
      if (!released && mounted) {
        await showMessage(context,
            'This payment cannot be released. Check its status after syncing.');
      }
    } catch (error) {
      if (mounted) await showMessage(context, describeError(error));
    }
    if (mounted) setState(() {});
  }

  Future<void> _complete(OpenGroup group, NearbyRole role) async {
    final session = NearbySession(role: role, purpose: commitsPurpose);
    var commits = group.meta.commits;
    Object? failure;
    await runNearbyExperience(
      context,
      session: session,
      working: 'Exchanging confirmations',
      done: 'Done',
      brand: widget.store.nearbyBrand,
      protocol: (channel) async {
        try {
          commits = await exchangeCommits(
              keys: group.keys,
              device: group.device,
              link: NearbyGroupLink(channel, session),
              held: commits);
          session.expectClose();
        } catch (e) {
          failure = e;
          rethrow;
        }
      },
    );
    final meta = group.meta
      ..commits = commits
      ..complete = isGroupComplete(group.keys, commits);
    await widget.store.saveMeta(meta);
    if (!mounted) return;
    if (failure != null) {
      await showMessage(context, describeError(failure!));
    } else if (!meta.complete) {
      await showMessage(context,
          'Still incomplete: exchange with another member who has the rest.');
    }
    if (mounted) setState(() {});
  }

  Future<void> _send(OpenGroup group) async {
    await pushMultisigPage<void>(
        context, SendPage(store: widget.store, group: group));
    if (mounted) setState(() {});
    await _sync();
  }

  Future<void> _sign(OpenGroup group) async {
    await signAsMember(context, widget.store, group);
    if (mounted) setState(() {});
    await _sync();
  }
}
