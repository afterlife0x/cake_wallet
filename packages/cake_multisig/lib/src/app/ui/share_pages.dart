import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../cake_multisig.dart';
import '../store.dart';
import 'common.dart';

/// System document picker and export UI, for backup files.
class MultisigBackupFiles {
  static const _channel = MethodChannel('cake_multisig/files');

  /// Replaces the system sheets in tests.
  @visibleForTesting
  static Future<bool> Function(String name, Uint8List bytes)? shareForTest;
  @visibleForTesting
  static Future<Uint8List?> Function()? pickForTest;

  /// Offers [bytes] as a file named [name] (Save to Files, AirDrop...). True
  /// once the user saved or sent it; false if they closed the sheet.
  static Future<bool> share(String name, Uint8List bytes) async {
    final override = shareForTest;
    if (override != null) return override(name, bytes);
    return await _channel
            .invokeMethod<bool>('share', {'name': name, 'bytes': bytes}) ??
        false;
  }

  /// A file the user chooses, or null if they cancelled.
  static Future<Uint8List?> pick() async {
    final override = pickForTest;
    if (override != null) return override();
    return _channel.invokeMethod<Uint8List>('pick');
  }
}

/// The shortest passphrase for a backup file, in characters (as for
/// Guardian share files).
const backupPassphraseLength = 12;

/// What a member must know before creating or joining a group: its share
/// lives only on this phone until it is backed up, and in a group where
/// every member signs, one lost share loses the funds.
String shareOnlyHereText({required int threshold, required int participants}) =>
    'Your share of this group will live only on this phone. Once the group '
    'is checked, back it up to a file with a passphrase: without a backup, '
    'losing or erasing this phone loses this share.'
    '${threshold == participants ? '\n\nEvery member must sign each payment. '
        'If any member loses their share without a backup, the funds can '
        'never be spent. A group where fewer members sign, such as 2 of 3, '
        'keeps working when one phone is lost.' : ''}';

/// Backs up this phone's share of [group] to a file the user keeps
/// elsewhere. True once the file was saved.
Future<bool> backUpShare(
    BuildContext context, MultisigStore store, OpenGroup group) async {
  final saved = await pushMultisigPage<bool>(
      context, BackupSharePage(store: store, group: group));
  return saved == true;
}

/// Asks the user to back up now, right after the group was checked.
Future<void> offerBackup(
    BuildContext context, MultisigStore store, OpenGroup group) async {
  if (group.meta.backedUp != null) return;
  if (!await confirm(
      context,
      'Back up this phone\'s share',
      'The group is ready. Its share on this phone exists nowhere else: '
          'save it now to a file protected by a passphrase.',
      yes: 'Back up now',
      no: 'Later')) {
    return;
  }
  if (context.mounted) await backUpShare(context, store, group);
}

class BackupSharePage extends StatefulWidget {
  const BackupSharePage({super.key, required this.store, required this.group});

  final MultisigStore store;
  final OpenGroup group;

  @override
  State<BackupSharePage> createState() => _BackupSharePageState();
}

class _BackupSharePageState extends State<BackupSharePage> {
  final _passphrase = TextEditingController();
  final _repeat = TextEditingController();
  bool _working = false;
  String? _problem;

  @override
  void dispose() {
    _passphrase.dispose();
    _repeat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.group.meta;
    final muted = Theme.of(context)
        .textTheme
        .bodyMedium
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Back up this phone\'s share')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(20),
        children: [
          Text(
              'The backup file lets you use "${meta.name}" again on a new '
              'phone, as member ${meta.me}. It holds only this phone\'s '
              'share: nobody can spend with it alone.',
              style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 12),
          Text(
              'Choose a passphrase of at least $backupPassphraseLength '
              'characters. Without it the file cannot be opened, and nobody '
              'can recover it for you. Keep the file somewhere other than '
              'this phone, such as Files on iCloud Drive or a computer, and '
              'the passphrase apart from the file.',
              style: muted),
          const SizedBox(height: 20),
          LabeledField(
            label: 'Passphrase',
            controller: _passphrase,
            obscureText: true,
            enabled: !_working,
            onChanged: (_) => setState(() => _problem = null),
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: 'Repeat the passphrase',
            controller: _repeat,
            obscureText: true,
            enabled: !_working,
            onChanged: (_) => setState(() => _problem = null),
          ),
          if (_problem != null) ...[
            const SizedBox(height: 12),
            Text(_problem!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 24),
          WideButton(
            label: 'Save the backup file',
            icon: Icons.save_alt,
            onPressed: _working ? null : _save,
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final passphrase = _passphrase.text;
    if (passphrase.runes.length < backupPassphraseLength) {
      setState(() => _problem =
          'Use at least $backupPassphraseLength characters.');
      return;
    }
    if (passphrase != _repeat.text) {
      setState(() => _problem = 'The two passphrases are different.');
      return;
    }
    setState(() => _working = true);
    try {
      // The file holds a share: the app's own confirmation, as for a
      // payment.
      if (!await widget.store.authorize(context)) return;
      final file = await widget.store.exportBackup(widget.group, passphrase);
      final saved = await MultisigBackupFiles.share(
          MultisigStore.backupFileName(widget.group.meta), file);
      if (!mounted) return;
      if (!saved) {
        setState(() => _problem =
            'The file was not saved. Save it to Files or send it to a '
            'device of yours.');
        return;
      }
      await widget.store.markBackedUp(widget.group.meta);
      if (!mounted) return;
      await showMessage(
          context,
          'Backup saved. Keep the passphrase apart from the file: anyone '
          'with both holds this phone\'s share.');
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _problem = describeError(e));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }
}

/// A context that outlives the system sheets: the page or sheet that started
/// a flow may be rebuilt away while the share sheet or the document picker
/// covers the app, and a dialog asked from its context would then never
/// show. The navigator itself stays.
BuildContext _lasting(BuildContext context) => Navigator.of(context).context;

/// Restores a group from a backup file on this phone. Returns the group's
/// id, or null.
Future<String?> restoreFromBackup(
    BuildContext origin, MultisigStore store) async {
  final context = _lasting(origin);
  final Uint8List? file;
  try {
    file = await MultisigBackupFiles.pick();
  } catch (e) {
    if (context.mounted) await showMessage(context, describeError(e));
    return null;
  }
  if (file == null || !context.mounted) return null;
  if (!isMemberBackup(file: file)) {
    await showMessage(context, 'That file is not a multisig backup.');
    return null;
  }
  while (context.mounted) {
    final passphrase = await _askPassphrase(context);
    if (passphrase == null || !context.mounted) return null;
    try {
      final meta = await store.restoreBackup(file, passphrase);
      if (!context.mounted) return meta.id;
      await showMessage(
          context,
          '"${meta.name}" is on this phone again: it is member ${meta.me} of '
          '${meta.participants}. Its balance appears after the first sync.\n\n'
          'Use the share on one phone only: if the old phone still has it, '
          'remove the group there. If you approved a payment on the old '
          'phone that has not gone through, finish it with the other signers '
          'before signing again.');
      return meta.id;
    } on MultisigError catch (e) {
      if (!context.mounted) return null;
      if (e.kind == ErrorKind.storage) {
        await showMessage(
            context, 'Wrong passphrase, or the file was changed.');
        continue;
      }
      await showMessage(
          context, 'That file is not a multisig backup this app can open.');
      return null;
    } on MultisigGroupExists catch (e) {
      if (context.mounted) await showMessage(context, e.toString());
      return null;
    } catch (e) {
      if (context.mounted) await showMessage(context, describeError(e));
      return null;
    }
  }
  return null;
}

Future<String?> _askPassphrase(BuildContext context) => showDialog<String>(
      context: context,
      builder: (_) => const _TextDialog(
          title: 'Backup passphrase', action: 'Open', obscure: true),
    );

/// A dialog with one text field. It owns its controller, which therefore
/// lives as long as the field, closing animation included.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.action,
    this.initial = '',
    this.obscure = false,
    this.maxLength,
    this.note,
  });

  final String title, action, initial;
  final bool obscure;
  final int? maxLength;
  final String? note;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              obscureText: widget.obscure,
              autocorrect: !widget.obscure,
              enableSuggestions: !widget.obscure,
              maxLength: widget.maxLength,
              onSubmitted: (text) => Navigator.of(context).pop(text),
            ),
            if (widget.note != null)
              Text(widget.note!, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(_controller.text),
              child: Text(widget.action)),
        ],
      );
}

/// Renames a group on this phone. True if the name changed.
Future<bool> renameGroup(
    BuildContext context, MultisigStore store, MultisigGroupMeta meta) async {
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(
      title: 'Rename the group',
      action: 'Save',
      initial: meta.name,
      maxLength: groupNameMaxLength,
      note: 'Only on this phone: other members keep their own name for it.',
    ),
  );
  if (name == null) return false;
  final before = meta.name;
  return await store.renameGroup(meta, name) != before;
}

/// Brings this phone up to date with another member: each phone learns the
/// group's payments the other took part in and it did not. Both phones open
/// it; one starts and the other joins. True if anything new was recorded.
Future<bool> multisigUpdateWithMember(
    BuildContext origin, MultisigStore store, OpenGroup group) async {
  final context = _lasting(origin);
  final role = await showDialog<NearbyRole>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Update with a member'),
      content: const Text(
          'Payments made without this phone appear once you meet a member '
          'who took part. Open this on both phones: tap Start on one and '
          'Join on the other.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel')),
        TextButton(
            onPressed: () => Navigator.of(dialog).pop(NearbyRole.responder),
            child: const Text('Join')),
        FilledButton(
            onPressed: () => Navigator.of(dialog).pop(NearbyRole.initiator),
            child: const Text('Start')),
      ],
    ),
  );
  if (role == null || !context.mounted) return false;
  final session = NearbySession(role: role, purpose: spendsPurpose);
  var received = <Uint8List>[];
  Object? failure;
  await runNearbyExperience(
    context,
    session: session,
    working: 'Updating payments',
    done: 'Done',
    brand: store.nearbyBrand,
    protocol: (channel) async {
      try {
        received = await exchangeSpends(
            keys: group.keys,
            wallet: group.wallet,
            link: NearbyGroupLink(channel, session),
            first: role == NearbyRole.initiator);
        session.expectClose();
      } catch (e) {
        failure = e;
        rethrow;
      }
    },
  );
  if (!context.mounted) return false;
  if (failure != null) {
    await showMessage(context, describeError(failure!));
    return false;
  }
  try {
    final report = await store.learnSpends(group, received);
    if (!context.mounted) return report.learned > 0;
    final added = report.learned + report.watching;
    await showMessage(
        context,
        [
          added == 0
              ? 'This phone already knew every payment of the other phone.'
              : '$added ${added == 1 ? 'payment' : 'payments'} added.',
          if (report.refused > 0)
            '${report.refused} could not be checked against the chain and '
                'were ignored.',
        ].join(' '));
    return report.learned > 0;
  } catch (e) {
    if (context.mounted) {
      await showMessage(
          context,
          'The payments were received but could not be checked with the '
          'node: ${describeError(e)} Update again once the node is reachable.');
    }
    return false;
  }
}
