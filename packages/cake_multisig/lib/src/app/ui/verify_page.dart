import 'package:flutter/material.dart';

import '../store.dart';
import 'common.dart';

/// The in-person check every member makes before a group is used: the same
/// fingerprint on every device, and exactly as many devices as the group has
/// members. The fingerprint alone does not reveal an extra member that a
/// dishonest coordinator added for itself (review finding H3): only counting
/// the devices does. So the user counts the phones first, and only then sees
/// how many members the group has; a different count stops the check.
class VerifyGroupPage extends StatefulWidget {
  const VerifyGroupPage({super.key, required this.store, required this.group});

  final MultisigStore store;
  final OpenGroup group;

  @override
  State<VerifyGroupPage> createState() => _VerifyGroupPageState();
}

class _VerifyGroupPageState extends State<VerifyGroupPage> {
  bool _sameSymbols = false;
  int? _counted;

  @override
  Widget build(BuildContext context) {
    final meta = widget.group.meta;
    final roster = widget.group.keys.roster();
    final scheme = Theme.of(context).colorScheme;
    final counts = [
      for (var n = 2; n <= (meta.participants > 5 ? meta.participants : 5); n++)
        n
    ];
    final matches = _counted == meta.participants;
    return Scaffold(
      appBar: AppBar(title: const Text('Check the group')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
              'Put every member\'s phone side by side. Each one must show '
              'these symbols, in this order:',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 16),
          GroupFingerprintView(keys: widget.group.keys),
          const SizedBox(height: 16),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _sameSymbols,
            onChanged: (v) => setState(() => _sameSymbols = v ?? false),
            title: Text('Every phone shows exactly these symbols, and '
                '${networkName(meta.network)}'),
            subtitle: const Text(
                'A phone on another network could not sign for this group.'),
          ),
          const SizedBox(height: 16),
          Text('How many phones are taking part, yours included?',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('Count the phones in front of you before you answer.',
              style: TextStyle(color: scheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final n in counts)
                ChoiceChip(
                  label: Text('$n'),
                  selected: _counted == n,
                  onSelected: (_) => setState(() => _counted = n),
                ),
            ],
          ),
          if (_counted != null && !matches) ...[
            const SizedBox(height: 16),
            Card(
              color: scheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                    'This group has ${meta.participants} members, but you '
                    'counted $_counted phones. Someone may have added a member '
                    'you cannot see. Do not use this group: remove it and '
                    'create it again with every member present.',
                    style: TextStyle(color: scheme.onErrorContainer)),
              ),
            ),
          ],
          if (matches) ...[
            const SizedBox(height: 16),
            Text(
                '${meta.participants} members, ${meta.threshold} of them '
                'must sign each payment:',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (var i = 1; i <= meta.participants; i++)
              Text('Member $i · ${memberFingerprint(roster, i)}'
                  '${i == meta.me ? '  (this phone)' : ''}'),
          ],
          const SizedBox(height: 24),
          WideButton(
            label: 'The group is correct',
            onPressed: _sameSymbols && matches ? _confirm : null,
          ),
          const SizedBox(height: 12),
          WideButton(
            label: 'Something does not match',
            primary: false,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }

  Future<void> _confirm() async {
    final meta = widget.group.meta..verified = true;
    await widget.store.saveMeta(meta);
    if (mounted) Navigator.of(context).pop(true);
  }
}
