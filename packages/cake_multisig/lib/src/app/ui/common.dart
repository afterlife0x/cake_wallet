import 'dart:async';
import 'dart:math' as math;

import 'package:cake_nearby/cake_nearby.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../cake_multisig.dart';
import '../store.dart';

/// The texts of the full-screen nearby experience, for multisig.
NearbyLabels multisigNearbyLabels(String working, String done,
        {String searching = 'Looking for the other phone',
        String doneHint = '',
        String? failureText}) =>
    NearbyLabels(
      searching: searching,
      searchingHint: 'Keep both phones unlocked, close together',
      found: 'Phone found',
      foundHint: 'Touch the two phones together',
      connectManually: 'Connect without touching',
      linking: 'Connecting securely',
      verifyTitle: 'Compare the codes',
      verifyHint: 'Both phones must show exactly the same symbols',
      codesMatch: 'Same symbols',
      codesDiffer: 'Different',
      waitingForOther: 'Waiting for the other phone',
      working: working,
      done: done,
      doneHint: doneHint,
      close: 'Close',
      cancel: 'Cancel',
      // Only this app's own text: a detail may come from the other phone.
      failure: (failure, detail) => failureText ?? nearbyFailureText(failure),
    );

/// Why a nearby session ended, in the user's words.
String nearbyFailureText(NearbyFailure failure) => switch (failure) {
      NearbyFailure.timeout => 'It took too long. Try again.',
      NearbyFailure.cancelled => 'Cancelled.',
      NearbyFailure.mismatch =>
        'The codes were different. Someone else may be listening: stop and try again.',
      NearbyFailure.tampered => 'The connection was tampered with.',
      NearbyFailure.wrongPurpose => 'The other phone is doing something else.',
      NearbyFailure.disconnected => 'The other phone disconnected.',
      NearbyFailure.protocol ||
      NearbyFailure.operation =>
        'It did not work. Try again.',
    };

/// Runs [protocol] over a new nearby [session] in the full-screen nearby
/// experience. The session is created once by the caller (never in a
/// builder, which may run again). Returns whether it completed.
Future<bool> runNearbyExperience(
  BuildContext context, {
  required NearbySession session,
  required Future<void> Function(NearbyVerifiedChannel channel) protocol,
  required String working,
  required String done,
  String doneHint = '',
  NearbyBrand? brand,
}) async {
  final completed = await Navigator.of(context).push<bool>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (page) => NearbyExperience(
      session: session,
      labels: multisigNearbyLabels(working, done, doneHint: doneHint),
      protocol: protocol,
      brand: brand,
      // The mark comes back when it is done: the other phone may run another
      // app, but each phone shows its own.
      peerBrand: brand,
      onFinished: (ok) => Navigator.of(page).pop(ok),
    ),
  ));
  return completed == true;
}

/// The coordinator's side in the full-screen nearby experience: the phones it
/// links one after another (members creating a group, signers of a payment)
/// each get the same touch, code and animation as any nearby exchange. The
/// protocol runs the sessions; this only shows the current one.
class CoordinatorNearby {
  CoordinatorNearby(
    this._context, {
    required this.count,
    required this.working,
    required this.done,
    this.brand,
  });

  final BuildContext _context;

  /// How many phones link to this one.
  final int count;
  String working, done;
  String _doneHint = '';
  String? _failure;
  final NearbyBrand? brand;

  final _current = ValueNotifier<(int, NearbySession)?>(null);
  final _texts = ValueNotifier(0);

  /// Changes what the screen says, for example once a payment is published.
  /// [failure] replaces the failure message of this phone's sessions.
  void update(
      {String? working, String? done, String? doneHint, String? failure}) {
    this.working = working ?? this.working;
    this.done = done ?? this.done;
    _doneHint = doneHint ?? _doneHint;
    _failure = failure ?? _failure;
    _texts.value++;
  }

  Route<void>? _route;
  Completer<void>? _closed;

  /// Completes once the user has closed the experience (at once if it was
  /// never shown), so nothing else is pushed above it.
  Future<void> finished() => _closed?.future ?? Future.value();

  /// Shows [session], the [link]th phone (1, 2, ...), in place of the last.
  void show(int link, NearbySession session) {
    _current.value = (link, session);
    if (_route != null) return;
    _closed = Completer<void>();
    final route = _route = MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (page) => ListenableBuilder(
        listenable: Listenable.merge([_current, _texts]),
        builder: (page, _) {
          final (link, session) = _current.value!;
          // The system back button (Android) does what the close button
          // does. Popping the route here would leave the session running and
          // this coordinator waiting for a route that is gone.
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              unawaited(session.cancel());
              close();
            },
            child: NearbyExperience(
              key: ObjectKey(session),
              session: session,
              labels: multisigNearbyLabels(
                link < count ? 'Connected. Next phone…' : working,
                done,
                searching: count == 1
                    ? 'Looking for the other phone'
                    : 'Looking for phone $link of $count',
                doneHint: _doneHint,
                failureText: _failure,
              ),
              protocol: null,
              brand: brand,
              peerBrand: brand,
              onFinished: (_) => close(),
            ),
          );
        },
      ),
    );
    unawaited(Navigator.of(_context).push(route));
  }

  /// Closes the experience, if it is still shown.
  void close() {
    final route = _route;
    _route = null;
    if (route != null && route.isActive) {
      Navigator.of(_context).removeRoute(route);
    }
    final closed = _closed;
    if (closed != null && !closed.isCompleted) closed.complete();
  }
}

/// A text field with its title above it, as Cake shows fields: a title inside
/// a filled, borderless field would collide with the field's edge.
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.enabled = true,
    this.maxLines = 1,
    this.obscureText = false,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final bool enabled;
  final int? maxLines;

  /// For a passphrase: hidden, and never corrected or suggested.
  final bool obscureText;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
          TextField(
            controller: controller,
            enabled: enabled,
            keyboardType: keyboardType,
            maxLines: obscureText ? 1 : maxLines,
            minLines: 1,
            obscureText: obscureText,
            autocorrect: !obscureText,
            enableSuggestions: !obscureText,
            onChanged: onChanged,
            // Tapping anywhere else hides the keyboard (iOS number pads have
            // no key for it).
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            decoration: InputDecoration(
              hintText: hint,
              floatingLabelBehavior: FloatingLabelBehavior.never,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
          ),
        ],
      );
}

/// A choice between a few numbers, with its title above it.
class NumberChoice extends StatelessWidget {
  const NumberChoice({
    super.key,
    required this.label,
    required this.values,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final List<int> values;
  final int value;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(label, style: Theme.of(context).textTheme.labelLarge),
          ),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              for (final v in values)
                ButtonSegment(value: v, label: Text('$v')),
            ],
            selected: {value},
            onSelectionChanged:
                onChanged == null ? null : (s) => onChanged!(s.single),
          ),
        ],
      );
}

/// A full-width button; [primary] is filled, the others outlined. Long
/// labels wrap inside the button instead of overflowing.
class WideButton extends StatelessWidget {
  const WideButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
        Flexible(child: Text(label, textAlign: TextAlign.center)),
      ],
    );
    const style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size.fromHeight(52)),
      padding: WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
    );
    return primary
        ? FilledButton(onPressed: onPressed, style: style, child: child)
        : OutlinedButton(onPressed: onPressed, style: style, child: child);
  }
}

/// Opens a multisig page over [context] with the themes around [context], as
/// dialogs are: a host app gives every multisig page its own theme by
/// wrapping the first one.
Future<T?> pushMultisigPage<T>(BuildContext context, Widget page) {
  final themed = InheritedTheme.captureAll(context, page);
  return Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => themed));
}

/// The group fingerprint: 16 symbols people compare in person, in two rows
/// of eight on every phone, so that phones side by side show the same layout.
class GroupFingerprintView extends StatelessWidget {
  const GroupFingerprintView({super.key, required this.keys});

  final GroupKeysHandle keys;

  static const _perRow = 8;
  static const _gap = 6.0;

  @override
  Widget build(BuildContext context) {
    final symbols = groupFingerprint(keys.info().transcriptHash);
    return LayoutBuilder(builder: (context, constraints) {
      final tile = math.min(
          38.0, (constraints.maxWidth - _gap * (_perRow - 1)) / _perRow);
      Widget cell(int symbol) => Container(
            width: tile,
            height: tile,
            padding: EdgeInsets.all(tile * .1),
            decoration: BoxDecoration(
              color: const Color(0xFF1B1722),
              borderRadius: BorderRadius.circular(8),
            ),
            child: NearbySymbol(index: symbol, size: tile * .8),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var start = 0; start < symbols.length; start += _perRow) ...[
            if (start > 0) const SizedBox(height: _gap),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = start;
                    i < math.min(start + _perRow, symbols.length);
                    i++) ...[
                  if (i > start) const SizedBox(width: _gap),
                  cell(symbols[i]),
                ],
              ],
            ),
          ],
        ],
      );
    });
  }
}

/// A member's short identity fingerprint, for the member list.
String memberFingerprint(RosterHandle roster, int index) =>
    (roster.fingerprint(index: index) ?? const <int>[])
        .take(4)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(' ');

/// The network's name, as members compare it in person.
String networkName(Network network) => switch (network) {
      Network.mainnet => 'Mainnet',
      Network.testnet => 'Testnet',
      Network.stagenet => 'Stagenet',
    };

/// What to tell the user. Text that comes from a node or the system is never
/// shown as is: a node could put anything in it.
String describeError(Object error) => switch (error) {
      MultisigError(kind: ErrorKind.node) =>
        'The node could not be reached, or it refused the request.',
      MultisigError(kind: ErrorKind.storage) =>
        'The multisig records on this device could not be read or saved.',
      MultisigError(kind: ErrorKind.wrongState) =>
        'Busy with another step. Try again in a moment.',
      MultisigError(kind: ErrorKind.other) => 'Something went wrong.',
      // Made by this app (an invalid address, a member's invalid message,
      // not enough funds): nothing from the node.
      MultisigError(:final message) => message,
      MultisigNodeUnavailable(:final message) => message,
      GroupProtocolException(:final reason) => reason,
      GroupIncompleteException(:final reason) =>
        'The group was created but not every member confirmed it ($reason).',
      KeystoreException(:final failure) => switch (failure) {
          KeystoreFailure.locked => 'Unlock the phone and try again.',
          KeystoreFailure.cancelled => 'Cancelled.',
          KeystoreFailure.unavailable =>
            'This device cannot keep multisig keys safely.',
          _ => 'The multisig key on this device could not be used.',
        },
      NearbyException(:final failure) => nearbyFailureText(failure),
      TimeoutException() => 'It took too long.',
      _ => 'Something went wrong.',
    };

Future<void> showMessage(BuildContext context, String message) =>
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: const Text('OK')),
        ],
      ),
    );

Future<bool> confirm(BuildContext context, String title, String body,
        {String yes = 'Continue', String no = 'Cancel'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(no)),
          FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(yes)),
        ],
      ),
    ) ==
    true;

/// A copyable line of text.
class CopyableText extends StatelessWidget {
  const CopyableText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () {
          Clipboard.setData(ClipboardData(text: text));
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Copied')));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(
                child: SelectableText(text,
                    style: const TextStyle(fontFamily: 'Courier'))),
            const Icon(Icons.copy, size: 18),
          ]),
        ),
      );
}
