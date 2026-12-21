import 'dart:async';
import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/material.dart';

import '../../../cake_multisig.dart';
import '../store.dart';
import 'common.dart';
import 'share_pages.dart';

/// Creates a group as its coordinator: the other members join one at a time
/// with their phones next to this one.
class CreateGroupPage extends StatefulWidget {
  const CreateGroupPage({super.key, required this.store});

  final MultisigStore store;

  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final _name = TextEditingController(text: 'My group');
  // 2 of 3 keeps working when one phone is lost; 2 of 2 does not.
  int _members = 3, _threshold = 2;
  bool _running = false;
  String? _status;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Create a group')),
        body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(20),
          children: [
            LabeledField(
              label: 'Name',
              controller: _name,
              enabled: !_running,
            ),
            const SizedBox(height: 20),
            NumberChoice(
              label: 'Members (phones)',
              values: const [2, 3, 4, 5],
              value: _members,
              onChanged: _running
                  ? null
                  : (n) => setState(() {
                        _members = n;
                        if (_threshold > n) _threshold = n;
                      }),
            ),
            const SizedBox(height: 20),
            NumberChoice(
              label: 'Signatures needed to spend',
              values: [for (var t = 2; t <= _members; t++) t],
              value: _threshold,
              onChanged:
                  _running ? null : (t) => setState(() => _threshold = t),
            ),
            if (_threshold == _members) ...[
              const SizedBox(height: 12),
              Text(
                  'Every member must sign each payment: if one phone is lost '
                  'without its backup, the funds can never be spent.',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 16),
            Text(
                'Each other member opens "Join a group" on their phone. They '
                'connect to this phone one after another.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 24),
            WideButton(label: 'Start', onPressed: _running ? null : _start),
            if (_status != null) ...[
              const SizedBox(height: 16),
              Text(_status!),
            ],
          ],
        ),
      );

  Future<void> _start() async {
    if (!await confirm(context, 'This phone\'s share',
        shareOnlyHereText(threshold: _threshold, participants: _members),
        yes: 'Continue')) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _running = true;
      _status = 'Checking the node…';
    });
    MultisigGroupMeta? meta;
    final nearby = CoordinatorNearby(
      context,
      count: _members - 1,
      working: 'Creating the group',
      done: 'Group created',
      brand: widget.store.nearbyBrand,
    );
    try {
      final network = await widget.store.network();
      final height = await chainHeight(await widget.store.node(network));
      final device = await DeviceKeysHandle.generate();
      if (!mounted) return;
      setState(() => _status = 'Connect each member\'s phone.');
      final name = cleanGroupName(_name.text) ?? 'Group';
      await coordinateNearbyCeremony(
        device: device,
        threshold: _threshold,
        participants: _members,
        name: name,
        // Members are 2, 3, ...: the coordinator is member 1.
        onSession: (participant, session) =>
            nearby.show(participant - 1, session),
        onKeys: (keys) async {
          meta = await widget.store.saveNew(
              name: name,
              device: device,
              keys: keys,
              network: network,
              restoreHeight: height);
          if (mounted) {
            setState(() => _status = 'Confirming with every member…');
          }
        },
        onCommitted: (commits) => _completed(meta!, commits),
      );
      await nearby.finished();
      if (mounted) Navigator.of(context).pop(meta?.id);
    } on GroupIncompleteException catch (e) {
      await _incomplete(meta, e.commits);
      await nearby.finished();
      if (mounted) {
        await showMessage(context, describeError(e));
        if (mounted) Navigator.of(context).pop(meta?.id);
      }
    } catch (e) {
      await nearby.finished();
      if (mounted) {
        setState(() {
          _running = false;
          _status = describeError(e);
        });
      }
    }
  }

  Future<void> _completed(
      MultisigGroupMeta meta, Map<int, Uint8List> commits) async {
    meta
      ..commits = commits
      ..complete = true;
    await widget.store.saveMeta(meta);
  }

  Future<void> _incomplete(
      MultisigGroupMeta? meta, Map<int, Uint8List> commits) async {
    if (meta == null) return;
    meta.commits = commits;
    await widget.store.saveMeta(meta);
  }
}

/// Joins a group a coordinator is creating, in the full-screen nearby
/// experience. Returns the new group's id, or null.
Future<String?> joinGroup(BuildContext context, MultisigStore store) async {
  final Network network;
  final int height;
  try {
    network = await store.network();
    height = await chainHeight(await store.node(network));
  } catch (e) {
    if (context.mounted) await showMessage(context, describeError(e));
    return null;
  }
  if (!context.mounted) return null;
  final device = await DeviceKeysHandle.generate();
  final session = NearbySession(
      role: NearbyRole.responder,
      purpose: ceremonyPurpose,
      timeout: groupSessionTimeout);
  MultisigGroupMeta? meta;
  String? name;
  Object? failure;
  final experience = context;
  await runNearbyExperience(
    context,
    session: session,
    working: 'Creating the group',
    done: 'Group created',
    brand: store.nearbyBrand,
    protocol: (channel) async {
      try {
        await joinCeremony(
          device: device,
          link: NearbyGroupLink(channel, session),
          accept: (setup) {
            name = setup.name;
            return confirm(
              experience,
              setup.name == null ? 'Join this group?' : 'Join "${setup.name}"?',
              '${setup.members.length} members, ${setup.threshold} signatures '
                  'needed to spend, on ${networkName(network)}. Every member '
                  'must use the same network. You will check it in person '
                  'afterwards.\n\n'
                  '${shareOnlyHereText(threshold: setup.threshold, participants: setup.members.length)}',
              yes: 'Join');
          },
          onKeys: (keys) async {
            meta = await store.saveNew(
                name: name ?? 'Group',
                device: device,
                keys: keys,
                network: network,
                restoreHeight: height);
          },
          onCommitted: (commits) async {
            meta!
              ..commits = commits
              ..complete = true;
            await store.saveMeta(meta!);
          },
        );
      } on GroupIncompleteException catch (e) {
        if (meta != null) {
          meta!.commits = e.commits;
          await store.saveMeta(meta!);
        }
        failure = e;
        rethrow;
      } catch (e) {
        failure = e;
        rethrow;
      }
    },
  );
  if (failure != null && context.mounted) {
    await showMessage(context, describeError(failure!));
  }
  return meta?.id;
}
