import "dart:async";
import "dart:convert";

import "package:cake_nearby/cake_nearby.dart";
import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:share_plus/share_plus.dart";
import "guardian_link.dart";
import "l10n/guardian_localizations.dart";
import "src/guardian_qr.dart";

export "l10n/guardian_localizations.dart";

part "guardian_nearby.dart";
part "guardian_setup.dart";

typedef GuardianScanner = Future<String?> Function(BuildContext);

/// Package strings. Falls back to English when a host app does not register
/// [GuardianLocalizations.delegate].
GuardianLocalizations guardianStrings(BuildContext context) =>
    GuardianLocalizations.of(context) ?? lookupGuardianLocalizations(const Locale("en"));

/// Register this in the host app instead of [GuardianLocalizations.delegate].
/// It accepts every locale and uses English where no translation exists,
/// like the host apps' own strings.
const LocalizationsDelegate<GuardianLocalizations> guardianLocalizationsDelegate =
    _GuardianLocalizationsDelegate();

class _GuardianLocalizationsDelegate extends LocalizationsDelegate<GuardianLocalizations> {
  const _GuardianLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<GuardianLocalizations> load(Locale locale) {
    final translated = GuardianLocalizations.supportedLocales
        .any((supported) => supported.languageCode == locale.languageCode);
    return SynchronousFuture(
        lookupGuardianLocalizations(translated ? locale : const Locale("en")));
  }

  @override
  bool shouldReload(_GuardianLocalizationsDelegate old) => false;
}

enum _Authorization { granted, denied, noPasscode }

class GuardianTransfer {
  // Bumped whenever the saved Guardians change so open custody pages refresh.
  static final _custodyChanged = ValueNotifier<int>(0);
  static const channel = MethodChannel("cake.guardian.transfer");
  static final Future<bool> available = _available();
  static Future<_Authorization>? _authorizationInFlight;
  // Match Cake Wallet's in-memory authenticated session: a short trip to the
  // other app (for example Cake Wallet <-> Cupcake during setup) does not
  // create a second prompt, but a longer time in the background does.
  // Secure Enclave operations still require user presence for every key use.
  // On Android the recipient keys are hardware Keystore keys that need a
  // strong biometric or the device credential (see android/ and docs/android.md).
  static const sessionTimeout = Duration(minutes: 5);
  static DateTime? _sessionAuthorizedAt;
  static DateTime? _backgroundSince;
  static AppLifecycleListener? _lifecycle;
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  static bool get _sessionAuthorized {
    if (_sessionAuthorizedAt == null) return false;
    final away = _backgroundSince;
    if (away != null && now().difference(away) >= sessionTimeout) {
      endSession();
      return false;
    }
    return true;
  }

  /// Forgets the vault authorization, for example when the host app locks,
  /// and the device authentication the native side keeps for it.
  static void endSession() {
    _sessionAuthorizedAt = null;
    _backgroundSince = null;
    if (_nativePlatform) {
      unawaited(channel.invokeMethod<void>("endSession").catchError((Object _) {}));
    }
  }

  /// iOS 17+ with the Secure Enclave, or Android 12+ with a hardware Keystore
  /// (never an emulator); [available] asks the platform.
  static bool get _nativePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  /// Whether "Open QR image" is offered. Android has no native QR image
  /// decoder in this plugin, so there the camera and the clipboard remain.
  static bool get canOpenQrImage => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void _watchLifecycle() {
    _lifecycle ??= AppLifecycleListener(
      onHide: () => _backgroundSince ??= now(),
      onShow: () {
        // Evaluate before clearing so that a long absence ends the session.
        if (_sessionAuthorized) _backgroundSince = null;
      },
    );
  }
  static Future<bool> _available() async {
    if (!_nativePlatform) {
      return false;
    }
    try {
      return await channel.invokeMethod<bool>("available") == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Authenticates access to the local Guardian vault. The vault itself still
  /// enforces Secure Enclave user presence for every key operation.
  /// Shares a single system authentication prompt across every Guardian view.
  /// [reason] is what the system prompt says the authentication is for.
  ///
  /// Two Flutter lifecycle observers can resume together, and iOS itself marks
  /// the app inactive while it presents LocalAuthentication. Starting another
  /// prompt in that interval invalidates the first context on some devices.
  static Future<bool> authorize({String? reason}) async =>
      await _authorization(reason) == _Authorization.granted;

  /// Like [authorize], and tells the user when the phone has no passcode: the
  /// system cannot ask then, and the action that led here would otherwise do
  /// nothing.
  static Future<bool> authorizeIn(BuildContext context, {String? reason}) async {
    final result = await _authorization(reason);
    if (result == _Authorization.noPasscode && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(guardianStrings(context).couldNotCompleteAction)));
    }
    return result == _Authorization.granted;
  }

  static Future<_Authorization> _authorization(String? reason) {
    if (_sessionAuthorized) return Future.value(_Authorization.granted);
    final pending = _authorizationInFlight;
    if (pending != null) return pending;

    final authorization = _authorize(reason);
    _authorizationInFlight = authorization;
    unawaited(authorization.whenComplete(() {
      if (identical(_authorizationInFlight, authorization)) {
        _authorizationInFlight = null;
      }
    }));
    return authorization;
  }

  static Future<_Authorization> _authorize(String? reason) async {
    if (!_nativePlatform) return _Authorization.denied;
    try {
      final authorized = await channel.invokeMethod<bool>(
              "authorize", reason == null ? null : {"reason": reason}) ==
          true;
      if (!authorized) return _Authorization.denied;
      _watchLifecycle();
      _sessionAuthorizedAt = now();
      _backgroundSince = null;
      return _Authorization.granted;
    } on PlatformException catch (error) {
      return error.code == "passcodeNotSet" ? _Authorization.noPasscode : _Authorization.denied;
    } catch (_) {
      return _Authorization.denied;
    }
  }

  static Future<void> openCustodyPage(BuildContext context, GuardianScanner scan) async {
    if (!await authorizeIn(context) || !context.mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => GuardianCustodyPage(scan: scan),
    ));
  }

  static Future<T> call<T>(String method, Map<String, dynamic> args) async =>
      (await channel.invokeMethod<T>(method, args))!;

  static Future<String?> read(
    BuildContext c,
    String type,
    GuardianScanner scan, {
    String? verifyPrompt,
    bool cameraOnly = false,
    String? inputSource,
  }) async {
    final l = guardianStrings(c);
    final source = inputSource ??
        (cameraOnly
            ? "camera"
            : await showModalBottomSheet<String>(
                context: c,
                builder: (s) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                          title: Text(l.scanQrCode),
                          onTap: () => Navigator.pop(s, "camera")),
                      if (canOpenQrImage)
                        ListTile(
                          title: Text(l.openQrImage),
                          onTap: () => Navigator.pop(s, "photo"),
                        ),
                      ListTile(
                          title: Text(l.pasteFromClipboard),
                          onTap: () => Navigator.pop(s, "paste")),
                    ],
                  ),
                ),
              ));
    if (source == null) {
      return null;
    }
    if (!c.mounted) {
      return null;
    }
    final String? text;
    if (source == "camera") {
      if (!c.mounted) {
        return null;
      }
      text = await scan(c);
    } else if (source == "paste") {
      final pasted = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? "";
      text = GuardianLink.packet(pasted) ?? pasted;
    } else {
      text = await channel.invokeMethod<String>("photo");
    }
    if (text == null || !c.mounted) {
      return null;
    }
    if (text.length > 2200 || !text.startsWith("cake-guardian.1.$type.")) {
      throw const FormatException("Unexpected Guardian message");
    }
    if (verifyPrompt != null) {
      if (!await verify(c, text, verifyPrompt)) return null;
    }
    return text;
  }

  /// Shows [prompt] with the message fingerprint and asks the user to confirm
  /// that it matches the code shown on the other device.
  static Future<bool> verify(BuildContext c, String text, String prompt) async {
    final code = await fingerprint(text);
    if (!c.mounted) {
      return false;
    }
    final l = guardianStrings(c);
    final ok = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
        title: Text(text.startsWith("cake-guardian.1.custody-key.")
            ? l.compareReplyCodeTitle
            : l.verifyWithContactTitle),
        content: Text("$prompt\n\n$code"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(l.cancel)),
          TextButton(onPressed: () => Navigator.pop(d, true), child: Text(l.codesMatch)),
        ],
      ),
    );
    return ok == true;
  }

  static Future<String> fingerprint(String text) async {
    final hash = await call<String>("fingerprint", {"text": text});
    return _displayCode(hash);
  }

  static String _displayCode(String hash) =>
      [for (var i = 0; i < 20; i += 4) hash.substring(i, i + 4)].join(" ").toUpperCase();

  static Future<void> show(
    BuildContext c,
    String title,
    String text, {
    bool offline = false,
    String? instructions,
  }) async {
    await showDialog<void>(
      context: c,
      builder: (d) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: GuardianMessagePanel(
          text: text,
          label: title,
          instructions: instructions,
          offline: offline,
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(d), child: Text(guardianStrings(c).done)),
        ],
      ),
    );
  }

  static Future<void> requestRecovery(BuildContext c) async {
    const args = {"purpose": "recovery"};
    final l = guardianStrings(c);
    final pending = await channel.invokeListMethod<Object?>("pending", args) ?? [];
    if (!c.mounted) {
      return;
    }
    String? choice;
    if (pending.isNotEmpty) {
      choice = await showModalBottomSheet<String>(
        context: c,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(l.requestAnotherGuardian),
                subtitle: Text(l.separateRequestPerGuardian),
                onTap: () => Navigator.pop(sheet, ""),
              ),
              for (final entry in pending.whereType<Map<Object?, Object?>>())
                ListTile(
                  title: Text(l.showPendingQrAgain),
                  subtitle: Text(_displayCode(entry["id"]! as String)),
                  onTap: () => Navigator.pop(sheet, entry["text"]! as String),
                ),
            ],
          ),
        ),
      );
      if (choice == null || !c.mounted) {
        return;
      }
    }
    final text = choice == null || choice.isEmpty ? await call<String>("request", args) : choice;
    if (c.mounted) {
      await show(c, l.recoveryRequest, text);
    }
  }
}

/// The same scannable message and transport actions in the wizard and Cupcake.
class GuardianMessagePanel extends StatefulWidget {
  const GuardianMessagePanel({
    required this.text,
    required this.label,
    this.instructions,
    this.offline = false,
    this.onShared,
    this.onHandoff,
    this.previewOnly = false,
    super.key,
  });
  final String text;
  final String label;
  final String? instructions;
  final bool offline;
  final VoidCallback? onShared;
  final bool previewOnly;
  final Future<void> Function(bool waiting)? onHandoff;

  @override
  State<GuardianMessagePanel> createState() => _GuardianMessagePanelState();
}

class _GuardianMessagePanelState extends State<GuardianMessagePanel> {
  late Future<(Uint8List?, String)> preview;
  bool working = false;
  String? feedback;

  Future<(Uint8List?, String)> load() async {
    final text = widget.text;
    Uint8List? bytes;
    try {
      bytes = defaultTargetPlatform == TargetPlatform.android
          ? await renderGuardianQr(text)
          : await GuardianTransfer.call<Uint8List>("qr", {"text": text});
    } on PlatformException {
      // Copying and opening a link can still proceed without an image.
    }
    return (bytes, await GuardianTransfer.fingerprint(text));
  }

  @override
  void initState() {
    super.initState();
    preview = load();
  }

  @override
  void didUpdateWidget(GuardianMessagePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) {
      preview = load();
      feedback = null;
    }
  }

  Future<void> act(Future<bool> Function() action,
      {String? success, required String failure, bool leavesApp = false}) async {
    if (working) return;
    setState(() {
      working = true;
      feedback = null;
    });
    final checkpoint = leavesApp ? widget.onHandoff : null;
    var shared = false;
    try {
      // iOS may lock Cake and dispose this screen before open/share returns.
      // Save the expected reply first. On cancellation resume the QR step.
      if (checkpoint != null) await checkpoint(true);
      if (!mounted) return;
      shared = await action();
      if (mounted && shared) {
        feedback = success;
        widget.onShared?.call();
      }
    } catch (_) {
      if (mounted) feedback = failure;
    } finally {
      if (mounted && !shared && checkpoint != null) {
        try {
          await checkpoint(false);
        } catch (_) {
          if (mounted) {
            feedback = guardianStrings(context).couldNotSavePlace;
          }
        }
      }
      if (mounted) setState(() => working = false);
    }
  }

  Rect get origin {
    final box = context.findRenderObject()! as RenderBox;
    return Rect.fromCenter(
        center: box.localToGlobal(box.size.center(Offset.zero)), width: 1, height: 1);
  }

  @override
  Widget build(BuildContext context) {
    final l = guardianStrings(context);
    final link = GuardianLink.fromPacket(widget.text);
    return FutureBuilder<(Uint8List?, String)>(
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Text(l.couldNotDisplayMessage);
        if (snapshot.connectionState != ConnectionState.done)
          return const Center(child: CircularProgressIndicator());
        final (bytes, code) = snapshot.requireData;
        Widget action(String title, IconData icon, VoidCallback callback, {bool primary = false}) {
          final handler = working ? null : callback;
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SizedBox(
                width: double.infinity,
                child: primary
                    ? FilledButton.icon(onPressed: handler, icon: Icon(icon), label: Text(title))
                    : OutlinedButton.icon(
                        onPressed: handler, icon: Icon(icon), label: Text(title))),
          );
        }

        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (bytes != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: AspectRatio(
                  aspectRatio: 1,
                  child: Image.memory(bytes,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.none,
                      semanticLabel: widget.label)),
            )
          else
            Text(l.qrUnavailable),
          if (!widget.text.startsWith("cake-guardian.1.offer.") &&
              !widget.text.startsWith("cake-guardian.1.receipt.")) ...[
            const SizedBox(height: 8),
            Text(
                widget.text.startsWith("cake-guardian.1.custody-key.")
                    ? l.replyCode
                    : widget.text.startsWith("cake-guardian.1.deposit-reply.")
                        ? l.deliveryCode
                        : l.verificationCode,
                style: Theme.of(context).textTheme.labelMedium),
            Text(code, textAlign: TextAlign.center),
          ],
          if (widget.instructions != null)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(widget.instructions!)),
          if (widget.offline)
            Padding(
                padding: const EdgeInsets.only(top: 8), child: Text(l.keepCupcakeOffline)),
          if (!widget.previewOnly) ...[
            if (link != null)
              action(
                  l.shareLink,
                  Icons.ios_share,
                  () => act(
                      () async =>
                          (await Share.shareUri(Uri.parse(link), sharePositionOrigin: origin))
                              .status ==
                          ShareResultStatus.success,
                      leavesApp: true,
                      failure: l.couldNotShareLink),
                  primary: widget.onHandoff == null),
            action(
                link == null ? l.copyMessage : l.copyLink,
                Icons.copy_outlined,
                () => act(() async {
                      await GuardianTransfer.channel
                          .invokeMethod<void>("copy", {"text": link ?? widget.text});
                      if (mounted && widget.onHandoff != null) await widget.onHandoff!(true);
                      return true;
                    }, success: l.copiedToClipboard, failure: l.couldNotCopy),
                primary: link == null),
            if (link != null)
              action(
                  l.openInCupcake,
                  Icons.open_in_new,
                  () => act(() async {
                        if (await GuardianTransfer.channel
                                .invokeMethod<bool>("openLink", {"text": link}) !=
                            true) {
                          throw StateError("unavailable");
                        }
                        return true;
                      },
                          leavesApp: true,
                          failure: l.couldNotOpenCupcake)),
            if (!widget.offline && bytes != null)
              action(
                  l.shareQrImage,
                  Icons.qr_code_2,
                  () => act(
                      () async =>
                          (await Share.shareXFiles(
                            [XFile.fromData(bytes, mimeType: "image/png", name: "guardian.png")],
                            fileNameOverrides: ["guardian.png"],
                            sharePositionOrigin: origin,
                          ))
                              .status ==
                          ShareResultStatus.success,
                      leavesApp: true,
                      failure: l.couldNotShareQrImage)),
          ],
          if (feedback != null) Semantics(liveRegion: true, child: Text(feedback!)),
        ]);
      },
    );
  }
}

class _CakeWalletLogo extends StatelessWidget {
  const _CakeWalletLogo({this.size = 24});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset("assets/cake_wallet.png",
      package: "guardian_transfer", width: size, height: size, semanticLabel: "Cake Wallet");
}

class GuardianCustodyPage extends StatefulWidget {
  const GuardianCustodyPage({required this.scan, this.initialSelection, super.key});
  final String? initialSelection;
  final GuardianScanner scan;
  @override
  State<GuardianCustodyPage> createState() => _GuardianCustodyState();
}

class _GuardianCustodyState extends State<GuardianCustodyPage> {
  Map<String, String> held = {};
  Map<String, int> importDates = {};
  bool busy = false;
  String? selected;
  bool returning = false;
  List<Map<Object?, Object?>> pending = [];
  String? error;
  bool nearbyAvailable = false;

  @override
  void initState() {
    super.initState();
    GuardianNearby.available.then((ok) {
      if (mounted && ok) setState(() => nearbyAvailable = true);
    });
    selected = widget.initialSelection;
    GuardianTransfer._custodyChanged.addListener(onCustodyChanged);
    run(refresh);
  }

  void onCustodyChanged() {
    if (mounted && !busy) run(refresh);
  }

  @override
  void dispose() {
    GuardianTransfer._custodyChanged.removeListener(onCustodyChanged);
    super.dispose();
  }

  Future<void> refresh() async {
    held = await GuardianTransfer.channel.invokeMapMethod<String, String>("list") ?? {};
    importDates = await GuardianTransfer.channel.invokeMapMethod<String, int>("importDates") ?? {};
    final entries =
        await GuardianTransfer.channel.invokeListMethod<Object?>("pending", {"purpose": "deposit"});
    pending = entries?.whereType<Map<Object?, Object?>>().toList() ?? [];
  }

  Future<void> run(Future<void> Function() task) async {
    if (busy) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } catch (_) {
      if (mounted) {
        final l = guardianStrings(context);
        error = returning ? l.checkRecoveryRequestError : l.couldNotCompleteAction;
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> setup({String? reply}) async {
    if (reply != null) {
      await GuardianTransfer.channel
          .invokeMethod<void>("setupProgress", {"text": reply, "waiting": true});
      if (!mounted) return;
    }
    await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => GuardianSetupPage(scan: widget.scan, pendingReply: reply)));
    if (mounted) await refresh();
  }

  Future<void> release(String id, String source) async {
    final request = await GuardianTransfer.read(
      context,
      "recovery",
      widget.scan,
      inputSource: source,
      verifyPrompt: guardianStrings(context).verifyRecoveryRequestPrompt(held[id]!),
    );
    if (request == null || !mounted) {
      return;
    }
    final text = await GuardianTransfer.call<String>("return", {"id": id, "text": request});
    if (mounted) {
      await GuardianTransfer.show(
          context, guardianStrings(context).encryptedGuardianForRecovery, text,
          offline: true);
    }
  }

  Future<void> forget(String id) async {
    final l = guardianStrings(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.deleteGuardianTitle(held[id]!)),
        content: Text(l.deleteGuardianWarning),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(l.keepGuardian)),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l.deleteFromDevice),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await GuardianTransfer.channel.invokeMethod<void>("forget", {"id": id});
    selected = null;
    returning = false;
    GuardianTransfer._custodyChanged.value++;
    await refresh();
  }

  Future<void> receipt(String id) async {
    final text = await GuardianTransfer.call<String>("receipt", {"id": id});
    if (mounted) {
      await GuardianTransfer.show(context, guardianStrings(context).custodyReceipt, text,
          offline: true);
    }
  }

  Widget detail(String id) {
    final l = guardianStrings(context);
    final name = held[id]!;
    return ListView(padding: const EdgeInsets.all(20), children: [
      const _CakeWalletLogo(size: 56),
      const SizedBox(height: 12),
      Text(name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      Text(l.importedOn(guardianDate(context, importDates[id])), textAlign: TextAlign.center),
      const SizedBox(height: 12),
      if (returning) ...[
        Text(l.getRecoveryRequestTitle, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(l.getRecoveryRequestInstructions),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: busy ? null : () => run(() => release(id, "paste")),
            icon: const Icon(Icons.content_paste),
            label: Text(l.pasteRecoveryRequest)),
        OutlinedButton.icon(
            onPressed: busy ? null : () => run(() => release(id, "camera")),
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(l.scanRecoveryRequest)),
      ] else ...[
        Text(l.savedGuardianInstructions),
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: busy
                ? null
                : () => setState(() {
                      returning = true;
                      error = null;
                    }),
            icon: const Icon(Icons.reply),
            label: Text(l.returnToOwner)),
        OutlinedButton.icon(
            onPressed: busy ? null : () => run(() => receipt(id)),
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(l.showCustodyReceipt)),
        const SizedBox(height: 24),
        OutlinedButton.icon(
            onPressed: busy ? null : () => run(() => forget(id)),
            icon: const Icon(Icons.delete_outline),
            label: Text(l.deleteFromDevice)),
      ],
      if (busy) const LinearProgressIndicator(),
      if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ]);
  }

  void goBack() {
    setState(() {
      if (returning) {
        returning = false;
      } else {
        selected = null;
      }
      error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = selected;
    final showDetail = id != null && held.containsKey(id);
    final theme = Theme.of(context);
    final l = guardianStrings(context);
    return PopScope(
      canPop: !showDetail,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && showDetail && !busy) goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: showDetail ? BackButton(onPressed: busy ? null : goBack) : null,
          title: Text(showDetail
              ? (returning ? l.returnGuardian : l.guardianDetails)
              : l.offlineGuardians),
        ),
        body: showDetail
            ? detail(id)
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  ...[
                    Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Text(l.receiveFromCakeWallet, style: theme.textTheme.titleLarge),
                            const SizedBox(height: 6),
                            Text(l.receiveFromCakeWalletInstructions),
                            const SizedBox(height: 12),
                            FilledButton(
                                onPressed: busy ? null : () => run(() => setup()),
                                child: Text(l.setUpGuardian)),
                            if (nearbyAvailable) ...[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                  key: const ValueKey("guardian_receive_nearby"),
                                  onPressed: busy
                                      ? null
                                      : () => run(() async {
                                            if (await GuardianNearby.receiveInteractive(context)) {
                                              await refresh();
                                            }
                                          }),
                                  icon: const Icon(Icons.tap_and_play),
                                  label: Text(l.nearbyReceive)),
                            ],
                          ]),
                        )),
                  ],
                  if (busy) const LinearProgressIndicator(),
                  if (error != null)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Semantics(
                            liveRegion: true,
                            child: Text(error!, style: TextStyle(color: theme.colorScheme.error)))),
                  ...[
                    const SizedBox(height: 28),
                    if (pending.isNotEmpty) ...[
                      ExpansionTile(
                        tilePadding: EdgeInsets.zero,
                        title: Text(l.inProgressCount(pending.length),
                            style: theme.textTheme.titleLarge),
                        children: [
                          for (final entry in pending)
                            ListTile(
                                title: Text(entry["expired"] == true
                                    ? l.expiredSetup
                                    : l.continueGuardianSetup),
                                subtitle: Text((entry["expired"] == true
                                        ? l.expiredSetupDetails
                                        : l.pendingSetupDetails)(
                                    (entry["id"]! as String).substring(0, 8).toUpperCase(),
                                    guardianDate(context, entry["created"] as int?),
                                    guardianDate(context, entry["expires"] as int?))),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: busy || entry["expired"] == true
                                    ? null
                                    : () => run(() => setup(reply: entry["text"]! as String))),
                        ],
                      ),
                      const SizedBox(height: 20),
                    ],
                    Text(l.savedGuardians, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    if (held.isEmpty && !busy)
                      Text(l.noSavedGuardians),
                    for (final entry in held.entries)
                      Card(
                          child: ListTile(
                        leading: const _CakeWalletLogo(size: 40),
                        minLeadingWidth: 44,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        visualDensity: VisualDensity.compact,
                        title: Text(entry.value),
                        subtitle: Text(l.savedGuardianSubtitle(
                            guardianDate(context, importDates[entry.key]),
                            entry.key.substring(0, 8))),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: busy
                            ? null
                            : () => setState(() {
                                  selected = entry.key;
                                  returning = false;
                                  error = null;
                                }),
                      )),
                  ],
                ],
              ),
      ),
    );
  }
}
