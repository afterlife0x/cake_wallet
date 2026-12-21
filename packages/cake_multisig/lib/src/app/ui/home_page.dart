import 'package:flutter/material.dart';

import '../../../cake_multisig.dart';
import '../store.dart';
import 'common.dart';
import 'create_page.dart';
import 'group_page.dart';
import 'share_pages.dart';

/// The multisig section: this phone's groups, and creating or joining one.
///
/// Beta: for a test network only. Nothing here may hold real funds before the
/// external audit.
class MultisigHomePage extends StatefulWidget {
  const MultisigHomePage(
      {super.key, required this.store, this.testNetworks = false});

  final MultisigStore store;

  /// Whether the settings offer test networks (stagenet, testnet): for
  /// development builds. Otherwise groups are on mainnet.
  final bool testNetworks;

  @override
  State<MultisigHomePage> createState() => _MultisigHomePageState();
}

class _MultisigHomePageState extends State<MultisigHomePage> {
  List<MultisigGroupMeta>? _groups;
  String? _error;

  /// Where new groups are created.
  Network? _network;

  @override
  void initState() {
    super.initState();
    _unlock();
  }

  Future<void> _unlock() async {
    setState(() => _error = null);
    try {
      await widget.store.unlock('Open your multisig groups');
      await _reload();
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    }
  }

  Future<void> _reload() async {
    final groups = await widget.store.groups();
    final network = await widget.store.network();
    if (mounted) {
      setState(() {
        _groups = groups;
        _network = network;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Multisig (beta)'),
          actions: [
            IconButton(onPressed: _settings, icon: const Icon(Icons.settings)),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                    _network == null || _network == Network.mainnet
                        ? 'Beta, not audited yet. Do not use real funds.'
                        : 'Test network: new groups are created on '
                            '${networkName(_network!)}. Its coins have no value.',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onTertiaryContainer)),
              ),
            ),
            if (_error != null) ...[
              Text(_error!),
              TextButton(onPressed: _unlock, child: const Text('Try again')),
            ],
            if (_groups != null) ...[
              for (final g in _groups!)
                ListTile(
                  leading: Icon(g.usable ? Icons.groups : Icons.warning_amber),
                  title: Text(g.name),
                  subtitle: Text('${g.threshold} of ${g.participants}'
                      '${g.network != Network.mainnet ? ' · ${networkName(g.network)}' : ''}'
                      '${!g.complete ? ' · incomplete' : !g.verified ? ' · not checked yet' : ''}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openGroup(g),
                ),
              if (_groups!.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Text('No groups on this phone yet.'),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _create,
                icon: const Icon(Icons.add),
                label: const Text('Create a group'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _join,
                icon: const Icon(Icons.group_add),
                label: const Text('Join a group'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _restore,
                icon: const Icon(Icons.settings_backup_restore),
                label: const Text('Restore from a backup file'),
              ),
            ],
          ],
        ),
      );

  Future<void> _openGroup(MultisigGroupMeta meta) async {
    await pushMultisigPage<void>(
        context, GroupPage(store: widget.store, meta: meta));
    await _reload();
  }

  Future<void> _create() async {
    final id = await pushMultisigPage<String>(
        context, CreateGroupPage(store: widget.store));
    await _afterNew(id);
  }

  Future<void> _join() async {
    final id = await joinGroup(context, widget.store);
    await _afterNew(id);
  }

  Future<void> _restore() async {
    final id = await restoreFromBackup(context, widget.store);
    await _afterNew(id);
  }

  Future<void> _afterNew(String? id) async {
    await _reload();
    final meta = _groups?.where((g) => g.id == id).firstOrNull;
    if (meta != null && mounted) await _openGroup(meta);
  }

  Future<void> _settings() async {
    if (await showMultisigSettings(context, widget.store,
        testNetworks: widget.testNetworks)) {
      await _reload();
    }
  }
}

/// The network a node serves, for an app without its own node settings.
class NetworkChoice extends StatelessWidget {
  const NetworkChoice(
      {super.key, required this.value, required this.onChanged});

  final Network value;
  final ValueChanged<Network> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<Network>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: Network.mainnet, label: Text('Mainnet')),
          ButtonSegment(value: Network.stagenet, label: Text('Stagenet')),
          ButtonSegment(value: Network.testnet, label: Text('Testnet')),
        ],
        selected: {value},
        onSelectionChanged: (s) => onChanged(s.single),
      );
}

/// The multisig settings dialog: the test network (or, without a host app,
/// the node and, with [testNetworks], its network). True if saved.
Future<bool> showMultisigSettings(BuildContext context, MultisigStore store,
    {bool testNetworks = true}) async {
  final current = await store.settings();
  if (!context.mounted) return false;
  final hosted = store.host != null;
  final node = TextEditingController(text: current.node);
  var network = current.network;
  var test = current.testNetwork;
  final saved = await showDialog<bool>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (dialog, setDialog) => AlertDialog(
        title: Text(hosted ? 'Test network' : 'Node'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hosted) ...[
                const Text('Mainnet groups use the Monero node chosen in '
                    'Settings, Monero Settings, Nodes.'),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: test,
                  onChanged: (v) => setDialog(() => test = v),
                  title: const Text('Create groups on stagenet'),
                  subtitle: const Text('Monero\'s test network. Its coins '
                      'have no value.'),
                ),
              ],
              if (!hosted || test) ...[
                const SizedBox(height: 8),
                LabeledField(
                  label: hosted ? 'Stagenet node' : 'Node address',
                  controller: node,
                  hint: hosted
                      ? 'http://stagenet.xmr-tw.org:38081/'
                      : 'http://127.0.0.1:18081/',
                  keyboardType: TextInputType.url,
                ),
              ],
              if (!hosted && testNetworks) ...[
                const SizedBox(height: 16),
                NetworkChoice(
                  value: network,
                  onChanged: (n) => setDialog(() => network = n),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Save')),
        ],
      ),
    ),
  );
  if (saved == true) {
    final text = node.text.trim();
    final uri = Uri.tryParse(text);
    final needsNode = !hosted || test;
    if (needsNode && (uri == null || !uri.hasScheme || !uri.hasAuthority)) {
      if (context.mounted) {
        await showMessage(context, 'That is not a node address.');
      }
    } else {
      await store.saveSettings(MultisigSettings(
        node: text,
        network: hosted
            ? Network.stagenet
            : testNetworks
                ? network
                : Network.mainnet,
        testNetwork: hosted && test,
      ));
      node.dispose();
      return true;
    }
  }
  node.dispose();
  return false;
}
