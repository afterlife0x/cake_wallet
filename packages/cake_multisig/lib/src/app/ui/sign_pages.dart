import 'dart:typed_data';

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/material.dart';

import '../../../cake_multisig.dart';
import '../store.dart';
import 'common.dart';

/// The most this beta pays in fees for one transaction.
final defaultMaxFee = BigInt.from(100000000000); // 0.1 XMR

Widget _summaryView(BuildContext context, Summary summary, {int? proposer}) =>
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (proposer != null) Text('Proposed by member $proposer'),
        for (final p in summary.payments) ...[
          const SizedBox(height: 8),
          Text('${formatXmr(p.amount)} XMR',
              style: Theme.of(context).textTheme.titleLarge),
          SelectableText('to ${p.address}',
              style: const TextStyle(fontFamily: 'Courier', fontSize: 12)),
        ],
        const SizedBox(height: 8),
        Text('Fee ${formatXmr(summary.fee)} XMR'),
        Text('Back to the group ${formatXmr(summary.change)} XMR'),
        Text('Signers: ${summary.signers.join(', ')}'),
        Text('Network: ${summary.network.name}'),
      ],
    );

/// Sends a payment as its proposer: builds it, then signs it with the other
/// signers in person, and publishes it.
class SendPage extends StatefulWidget {
  const SendPage({super.key, required this.store, required this.group});

  final MultisigStore store;
  final OpenGroup group;

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> {
  /// setState for code that ran after an await: the page may be gone.
  void _update(VoidCallback change) {
    if (mounted) setState(change);
  }

  final _address = TextEditingController();
  final _amount = TextEditingController();
  final _cosigners = <int>{};
  Uint8List? _proposal;
  Summary? _summary;

  /// Signed but not published yet (the node failed): published again
  /// without signing again.
  SignedTransaction? _signed;
  bool _busy = false;
  String? _status;

  int get _needed => widget.group.meta.threshold - 1;

  @override
  void initState() {
    super.initState();
    // When every other member must sign (a t-of-t group), there is nothing to
    // choose: they are all selected.
    final meta = widget.group.meta;
    if (_needed == meta.participants - 1) {
      _cosigners.addAll([
        for (var i = 1; i <= meta.participants; i++)
          if (i != meta.me) i
      ]);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final meta = widget.group.meta;
    return Scaffold(
      appBar: AppBar(title: const Text('Send')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(20),
        children: [
          if (_summary == null) ...[
            LabeledField(
              label: 'Address',
              controller: _address,
              hint: 'Monero address',
              maxLines: 3,
            ),
            const SizedBox(height: 20),
            LabeledField(
              label: 'Amount (XMR)',
              controller: _amount,
              hint: '0.0',
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 24),
            Text('Sign with $_needed other member${_needed == 1 ? '' : 's'}',
                style: Theme.of(context).textTheme.labelLarge),
            for (var i = 1; i <= meta.participants; i++)
              if (i != meta.me)
                CheckboxListTile(
                  value: _cosigners.contains(i),
                  title: Text('Member $i'),
                  onChanged: (v) => setState(() {
                    if (v == true && _cosigners.length < _needed) {
                      _cosigners.add(i);
                    } else {
                      _cosigners.remove(i);
                    }
                  }),
                ),
            const SizedBox(height: 16),
            WideButton(
              label: 'Review',
              onPressed: _busy || _cosigners.length != _needed ? null : _review,
            ),
          ] else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _summaryView(context, _summary!),
              ),
            ),
            const SizedBox(height: 16),
            if (_signed != null && !_busy)
              WideButton(
                label: 'Publish again',
                onPressed: () => _publish(_signed!),
              )
            else if (!_busy)
              WideButton(
                label: 'Sign with the other members',
                onPressed: _signTogether,
              ),
          ],
          if (_busy)
            const Padding(
                padding: EdgeInsets.only(top: 16),
                child: LinearProgressIndicator()),
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(_status!),
          ],
        ],
      ),
    );
  }

  Future<void> _review() async {
    final amount = parseXmr(_amount.text);
    if (amount == null || amount <= BigInt.zero) {
      await showMessage(context, 'Enter an amount like 1.25');
      return;
    }
    _update(() {
      _busy = true;
      _status = 'Preparing the payment…';
    });
    NodeConnection? node;
    try {
      final group = widget.group;
      _update(() => _status = 'Updating the group…');
      await widget.store.syncGroup(group).timeout(MultisigStore.syncLimit);
      // Waits for a download already running in the background instead of
      // starting a second one; quick once it is done.
      _update(
          () => _status = 'Getting what the payment needs from the network…');
      await widget.store
          .warmDecoysFor(group.meta.network)
          .catchError((Object _) {});
      _update(() => _status = 'Building the payment…');
      final source = await widget.store.node(group.meta.network);
      node = source.connect();
      final signers = Uint16List.fromList(
          ({group.meta.me, ..._cosigners}.toList()..sort()));
      final proposal = await propose(
        wallet: group.wallet,
        keys: group.keys,
        node: node.call,
        login: source.login,
        network: group.meta.network,
        signers: signers,
        payments: [Payment(address: _address.text.trim(), amount: amount)],
        priority: Priority.normal,
        maxFee: defaultMaxFee,
      );
      final summary = await summarize(keys: group.keys, proposal: proposal);
      _update(() {
        _proposal = proposal;
        _summary = summary;
        _status = 'Check the payment, then sign it with the other members.';
      });
    } catch (e) {
      _update(() => _status = describeError(e));
    } finally {
      node?.close();
      await widget.store.saveWallet(widget.group);
      _update(() => _busy = false);
    }
  }

  Future<void> _signTogether() async {
    if (!await widget.store.authorizePayment(context) || !mounted) return;
    _update(() {
      _busy = true;
      _status = 'Connect each signer\'s phone to this one.';
    });
    final group = widget.group;
    final summary = _summary!;
    final total =
        summary.payments.fold(BigInt.zero, (sum, p) => sum + p.amount);
    final nearby = CoordinatorNearby(
      context,
      count: _needed,
      working: _needed == 1
          ? 'Waiting for the other phone to approve'
          : 'Waiting for the other phones to approve',
      done: 'Sent ${formatXmr(total)} XMR',
      brand: widget.store.nearbyBrand,
    );
    String? hash;
    Object? notPublished;
    try {
      // Checked before anyone signs, so a node this app may not use (Tor,
      // no node chosen) stops the payment before it exists.
      await widget.store.node(widget.group.meta.network);
      await coordinateNearbySigning(
        persistence: widget.store.signingPersistence(group),
        device: group.device,
        keys: group.keys,
        wallet: group.wallet,
        proposal: _proposal!,
        network: group.meta.network,
        onSession: nearby.show,
        // Published while the screen still shows the signing, so it ends
        // with the payment sent, or with why it was not.
        publish: (signed) async {
          _update(() => _signed = signed);
          nearby.update(working: 'Publishing');
          try {
            hash = await _broadcast(signed);
          } catch (e) {
            notPublished = e;
            nearby.update(
                failure: 'Signed, but not published: ${describeError(e)}');
            throw const NearbyException(NearbyFailure.operation,
                detail: 'not published');
          }
          nearby.update(doneHint: 'Transaction ${hash!.substring(0, 16)}…');
        },
      );
      await nearby.finished();
      _update(() {
        _signed = null;
        _status = 'Sent. Transaction $hash';
      });
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      await nearby.finished();
      final failure = notPublished;
      _update(() => _status = failure == null
          ? describeError(e)
          : 'Signed, but not published: ${describeError(failure)} Check '
              'the node, then publish again.');
    } finally {
      await widget.store.saveWallet(group);
      _update(() => _busy = false);
    }
  }

  /// Publishes [signed] and remembers it was, so the group page does not
  /// offer to release it while it waits for a block. Returns its hash.
  Future<String> _broadcast(SignedTransaction signed) async {
    final source = await widget.store.node(widget.group.meta.network);
    final node = source.connect();
    try {
      await signed.publish(node: node.call, login: source.login);
    } finally {
      node.close();
    }
    final meta = widget.group.meta;
    meta.published.add(_hex(_summary!.id));
    await widget.store.saveMeta(meta);
    return _hex(signed.hash());
  }

  /// Publishes again a payment that was signed but not published.
  Future<void> _publish(SignedTransaction signed) async {
    _update(() {
      _busy = true;
      _status = 'Publishing…';
    });
    try {
      final hash = await _broadcast(signed);
      _update(() {
        _signed = null;
        _status = 'Sent. Transaction $hash';
      });
      if (mounted) await showMessage(context, 'Sent.\n\nTransaction:\n$hash');
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      _update(() => _status = 'Signed, but not published: '
          '${describeError(e)} Check the node, then publish again.');
    } finally {
      await widget.store.saveWallet(widget.group);
      _update(() => _busy = false);
    }
  }
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Signs a payment another member proposes, in the full-screen nearby
/// experience: this phone rebuilds the payment from the proposal and shows it
/// before anything is signed.
Future<void> signAsMember(
    BuildContext context, MultisigStore store, OpenGroup group) async {
  if (!await store.authorizePayment(context) || !context.mounted) return;
  // Up to date before pairing: a wallet behind the proposer's would only
  // fail once the proposal arrives.
  try {
    await store.syncGroup(group).timeout(MultisigStore.syncLimit);
  } catch (e) {
    if (context.mounted) await showMessage(context, describeError(e));
    return;
  }
  if (!context.mounted) return;
  final session = NearbySession(
      role: NearbyRole.responder,
      purpose: signingPurpose,
      timeout: groupSessionTimeout);
  Object? failure;
  SignedTransaction? signed;
  final host = context;
  await runNearbyExperience(
    context,
    session: session,
    working: 'Signing',
    done: 'Signed',
    doneHint: 'The proposer publishes the payment.',
    brand: store.nearbyBrand,
    protocol: (channel) async {
      try {
        signed = await joinSigning(
          persistence: store.signingPersistence(group),
          device: group.device,
          keys: group.keys,
          wallet: group.wallet,
          link: NearbyGroupLink(channel, session),
          network: group.meta.network,
          maxFee: defaultMaxFee,
          accept: (request) async =>
              await showDialog<bool>(
                context: host,
                barrierDismissible: false,
                builder: (dialog) => AlertDialog(
                  title: const Text('Approve this payment?'),
                  content: SingleChildScrollView(
                      child: _summaryView(dialog, request.summary,
                          proposer: request.proposer)),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.of(dialog).pop(false),
                        child: const Text('Decline')),
                    FilledButton(
                        onPressed: () => Navigator.of(dialog).pop(true),
                        child: const Text('Approve')),
                  ],
                ),
              ) ==
              true,
        );
      } catch (e) {
        failure = e;
        rethrow;
      }
    },
  );
  await store.saveWallet(group);
  if (!context.mounted) return;
  if (failure != null) {
    await showMessage(context, describeError(failure!));
  } else if (signed != null) {
    await showMessage(context,
        'Signed. The proposer publishes the payment; it appears here after the next sync.');
  }
}
