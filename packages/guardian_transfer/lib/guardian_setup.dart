part of "guardian_transfer.dart";

String guardianDate(BuildContext context, int? milliseconds) {
  if (milliseconds == null) return guardianStrings(context).dateNotRecorded;
  final local = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final labels = MaterialLocalizations.of(context);
  return "${labels.formatMediumDate(local)} · ${TimeOfDay.fromDateTime(local).format(context)}";
}

DateTime? guardianOfferDay(String? packet) {
  if (packet == null) return null;
  final fields = packet.split(".");
  if (fields.length != 4 || !["offer", "custody-key"].contains(fields[2])) return null;
  try {
    final bytes = base64.decode(fields[3]);
    if (bytes.length != (fields[2] == "offer" ? 36 : 101)) return null;
    final days = ByteData.sublistView(bytes).getUint32(0);
    if (days > 1000000) return null;
    return DateTime.fromMillisecondsSinceEpoch(days * Duration.millisecondsPerDay, isUtc: true);
  } on FormatException {
    return null;
  }
}

class GuardianInvitationDates extends StatelessWidget {
  const GuardianInvitationDates(this.packet, {super.key});
  final String? packet;
  @override
  Widget build(BuildContext context) {
    final day = guardianOfferDay(packet);
    if (day == null) return const SizedBox.shrink();
    final expiry = day.add(const Duration(days: 30));
    final l = guardianStrings(context);
    final created = MaterialLocalizations.of(context).formatMediumDate(day);
    final expires = guardianDate(context, expiry.millisecondsSinceEpoch);
    return Text(
        DateTime.now().isBefore(expiry)
            ? l.invitationExpiresDates(created, expires)
            : l.invitationExpiredDates(created, expires),
        style: Theme.of(context).textTheme.bodySmall);
  }
}

class GuardianComparisonCode extends StatefulWidget {
  const GuardianComparisonCode(this.packet, this.label, {super.key});
  final String packet, label;
  @override
  State<GuardianComparisonCode> createState() => _ComparisonCodeState();
}

class _ComparisonCodeState extends State<GuardianComparisonCode> {
  late Future<String> code = GuardianTransfer.fingerprint(widget.packet);
  @override
  void didUpdateWidget(GuardianComparisonCode old) {
    super.didUpdateWidget(old);
    if (old.packet != widget.packet) code = GuardianTransfer.fingerprint(widget.packet);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
      future: code,
      builder: (context, snapshot) => Text(
          snapshot.hasData ? "${widget.label}\n${snapshot.requireData}" : widget.label,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium));
}

/// Navigation stays visible while the QR and instructions scroll.
class GuardianWizardLayout extends StatelessWidget {
  const GuardianWizardLayout({required this.body, required this.footer, super.key});
  final Widget body;
  final Widget footer;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
            child: DefaultTextStyle.merge(
                style: TextStyle(color: Theme.of(context).colorScheme.onSurface), child: body)),
        const Divider(height: 1),
        SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: SizedBox(width: double.infinity, child: footer)),
      ]);
}

enum _SetupStep { invitation, reply, delivery, verify, saved }

class GuardianSetupPage extends StatefulWidget {
  const GuardianSetupPage({required this.scan, this.pendingReply, this.waiting = true, super.key})
      : initialLink = null,
        onReviewed = null;
  const GuardianSetupPage._link(this.scan, this.initialLink, this.onReviewed)
      : pendingReply = null,
        waiting = false;
  final GuardianScanner scan;
  final String? initialLink, pendingReply;
  final bool waiting;
  final VoidCallback? onReviewed;

  // A delivery opened from Messages can arrive while its reply is still on screen.
  static final _openPages = <_GuardianSetupState>[];
  static Future<void> openLink(NavigatorState navigator, GuardianScanner scan, String link) async {
    final packet = GuardianLink.packet(link);
    for (final page in _openPages.reversed.toList()) {
      if (!page.mounted ||
          Navigator.of(page.context) != navigator ||
          ModalRoute.of(page.context)?.isCurrent != true) continue;
      if (page.processing != null) await page.processing;
      if (!navigator.mounted) return;
      if (!page.mounted || ModalRoute.of(page.context)?.isCurrent != true) break;
      if (packet != null && (packet == page.offer || packet == page.deposit)) return;
      if (packet != null &&
          (page.step == _SetupStep.invitation && page.offer == null ||
              page.expectingDelivery && packet.startsWith("cake-guardian.1.deposit-reply."))) {
        await page.run(() => page.review(packet));
        return;
      }
      break;
    }
    final reviewed = Completer<void>();
    final closed = navigator.push<void>(MaterialPageRoute(
        builder: (_) => GuardianSetupPage._link(scan, link, () {
          if (!reviewed.isCompleted) reviewed.complete();
        })));
    await Future.any<void>([reviewed.future, closed.then((_) {})]);
  }

  @override
  State<GuardianSetupPage> createState() => _GuardianSetupState();
}

class _GuardianSetupState extends State<GuardianSetupPage> with WidgetsBindingObserver {
  _SetupStep step = _SetupStep.invitation;
  String? inspectedOffer, offer, reply, deposit, code, receipt, error;
  final name = TextEditingController();
  int? expires;
  String? usedID;
  bool matches = false, copied = false, paused = false;
  Future<void>? processing;
  bool get busy => processing != null;
  bool get expectingDelivery => step == _SetupStep.reply || step == _SetupStep.delivery;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GuardianSetupPage._openPages.add(this);
    reply = widget.pendingReply;
    if (reply != null) step = widget.waiting ? _SetupStep.delivery : _SetupStep.reply;
    if (widget.initialLink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await run(() async {
          final packet = GuardianLink.packet(widget.initialLink!);
          if (packet == null) throw const FormatException();
          await review(packet);
        });
        if (mounted) widget.onReviewed?.call();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GuardianSetupPage._openPages.remove(this);
    name.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) paused = true;
    if (state == AppLifecycleState.resumed && paused) {
      paused = false;
      if (step == _SetupStep.reply && copied && !busy) setState(() => step = _SetupStep.delivery);
    }
  }

  Future<void> progress({bool pause = false}) async {
    if (reply != null)
      await GuardianTransfer.channel.invokeMethod<void>("setupProgress", {
        "text": reply,
        "waiting": true,
        "pause": pause,
      });
  }

  Future<void> run(Future<void> Function() operation) async {
    if (busy) return;
    final done = Completer<void>();
    setState(() {
      processing = done.future;
      error = null;
    });
    try {
      await operation();
    } on PlatformException catch (failure) {
      if (failure.code == "sameBackup" && failure.details is String)
        usedID = failure.details as String;
      if (mounted) {
        final l = guardianStrings(context);
        error = switch (failure.code) {
          "expired" => l.errorInvitationExpired,
          "alreadyImported" => l.errorAlreadyImported,
          "wrongDevice" => l.errorWrongDevice,
          "wrongInvitation" => l.errorWrongInvitation,
          "sameBackup" => l.errorSameBackup,
          "authentication" => l.errorAuthentication,
          "storage" => l.errorStorage,
          "invalid" => l.errorInvalidMessage,
          _ => l.errorDeviceOperation,
        };
      }
    } catch (_) {
      if (mounted) {
        final l = guardianStrings(context);
        error = step == _SetupStep.verify ? l.errorCouldNotSave : l.errorCheckLink;
      }
    } finally {
      if (mounted) setState(() => processing = null);
      done.complete();
    }
  }

  Future<void> read(bool paste) async {
    final value = paste
        ? (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim()
        : await widget.scan(context);
    if (!mounted || !paste && value == null) return;
    final packet = GuardianLink.packet(value ?? "") ?? value;
    if (packet == null || GuardianLink.fromPacket(packet) == null) throw const FormatException();
    await review(packet);
  }

  Future<void> review(String packet) async {
    if (expectingDelivery && !packet.startsWith("cake-guardian.1.deposit-reply.")) {
      error = guardianStrings(context).errorExpectDelivery;
      return;
    }
    if (packet.startsWith("cake-guardian.1.offer.")) inspectedOffer = packet;
    usedID = null;
    final status =
        await GuardianTransfer.channel.invokeMapMethod<String, Object?>("inspectImport", {
      "text": packet,
      if (expectingDelivery) "expectedReply": reply,
    });
    if (!mounted) return;
    final kind = status?["kind"];
    if (kind == "used") {
      usedID = status?["id"] as String?;
      error = guardianStrings(context).errorAlreadyImportedGuardian;
      return;
    }
    if (kind == "offer") {
      offer = packet;
      step = _SetupStep.invitation;
      return;
    }
    if (kind != "deposit") throw const FormatException();
    final fingerprint = await GuardianTransfer.fingerprint(packet);
    if (!mounted) return;
    expires = status?["expires"] as int?;
    deposit = packet;
    code = fingerprint;
    matches = false;
    name.clear();
    step = _SetupStep.verify;
  }

  Future<void> createReply() async {
    final text = await GuardianTransfer.call<String>("answerOffer", {"text": offer!});
    if (!mounted) return;
    reply = text;
    step = _SetupStep.reply;
  }

  Future<void> save() async {
    if (step != _SetupStep.verify || !matches || name.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    final text = await GuardianTransfer.call<String>("accept", {
      "text": deposit!,
      "name": name.text.trim(),
      "purpose": "deposit",
    });
    GuardianTransfer._custodyChanged.value++;
    if (!mounted) return;
    receipt = text;
    copied = false;
    step = _SetupStep.saved;
  }

  Future<void> copy(String text) async {
    try {
      await GuardianTransfer.channel.invokeMethod<void>("copy", {"text": text});
      if (step == _SetupStep.reply) await progress();
      if (mounted) copied = true;
    } on PlatformException {
      if (mounted) error = guardianStrings(context).errorCopyOrShowQr;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = guardianStrings(context);
    final saved = step == _SetupStep.saved;
    final sending = step == _SetupStep.reply || saved;
    final title = switch (step) {
      _SetupStep.invitation => l.stepInvitation,
      _SetupStep.reply => l.stepReply,
      _SetupStep.delivery => l.stepDelivery,
      _SetupStep.verify => l.stepVerify,
      _SetupStep.saved => l.stepSaved,
    };
    final canRead = usedID == null &&
        (step == _SetupStep.invitation && offer == null || step == _SetupStep.delivery);
    final primary = switch (step) {
      _SetupStep.invitation when offer != null => l.createReply,
      _SetupStep.reply => l.continueAction,
      _SetupStep.verify => l.saveGuardian,
      _SetupStep.saved => l.done,
      _ => null,
    };
    void next() {
      switch (step) {
        case _SetupStep.invitation:
          run(createReply);
        case _SetupStep.reply:
          run(() async {
            await progress();
            if (mounted) step = _SetupStep.delivery;
          });
        case _SetupStep.verify:
          run(save);
        case _SetupStep.saved:
          Navigator.pop(context);
        case _SetupStep.delivery:
          break;
      }
    }

    final ready = !busy && (step != _SetupStep.verify || matches && name.text.trim().isNotEmpty);
    return PopScope(
        canPop: !busy,
        onPopInvokedWithResult: (popped, _) {
          if (popped && reply != null && step != _SetupStep.saved) {
            unawaited(progress(pause: true).catchError((Object _) {}));
          }
        },
        child: Scaffold(
          appBar: AppBar(title: Text(l.guardianSetup)),
          body: GuardianWizardLayout(
            body: ListView(
                key: ValueKey(step),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                children: [
                  Text(
                      usedID != null
                          ? l.savedOnThisDevice
                          : saved
                              ? l.setupComplete
                              : l.stepOfFour(step.index + 1),
                      style: theme.textTheme.labelLarge),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: saved ? 1 : (step.index + 1) / 4),
                  const SizedBox(height: 12),
                  Text(usedID == null ? title : l.existingGuardian,
                      style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  if (sending)
                    GuardianMessagePanel(
                        text: saved ? receipt! : reply!,
                        label: title,
                        previewOnly: true,
                        instructions:
                            saved ? l.sendReceiptInstructions : l.sendReplyInstructions),
                  if (step == _SetupStep.invitation && usedID == null)
                    Text(offer == null
                        ? l.openInvitationInstructions
                        : l.createReplyInstructions),
                  if (step == _SetupStep.delivery)
                    Text(l.waitForDeliveryInstructions),
                  if (step == _SetupStep.invitation && inspectedOffer != null)
                    GuardianInvitationDates(inspectedOffer),
                  if (step == _SetupStep.delivery && reply != null)
                    GuardianComparisonCode(reply!, l.replyCodeCompareWithCake),
                  if (canRead) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                        onPressed: busy ? null : () => run(() => read(true)),
                        icon: const Icon(Icons.content_paste),
                        label: Text(l.pasteLink)),
                    OutlinedButton.icon(
                        onPressed: busy ? null : () => run(() => read(false)),
                        icon: const Icon(Icons.qr_code_scanner),
                        label: Text(l.scanQrCode)),
                  ],
                  if (step == _SetupStep.delivery)
                    TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                  step = _SetupStep.reply;
                                  copied = false;
                                  error = null;
                                }),
                        child: Text(l.showReplyAgain)),
                  if (step == _SetupStep.verify && usedID == null) ...[
                    Text(l.matchDeliveryCodeInstructions),
                    const SizedBox(height: 12),
                    Text(l.deliveryCode, textAlign: TextAlign.center),
                    Text(code!, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                    if (expires != null)
                      Text(l.validUntil(guardianDate(context, expires)),
                          textAlign: TextAlign.center),
                    CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: matches,
                        title: Text(l.theCodesMatch),
                        onChanged:
                            busy ? null : (value) => setState(() => matches = value == true)),
                    TextField(
                        controller: name,
                        maxLength: 64,
                        enabled: !busy,
                        decoration: InputDecoration(labelText: l.localNameLabel),
                        onChanged: (_) => setState(() {})),
                  ],
                  if (busy) const LinearProgressIndicator(),
                ]),
            footer: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null)
                    Semantics(
                        liveRegion: true,
                        child: Text(error!, style: TextStyle(color: theme.colorScheme.error))),
                  if (usedID != null)
                    OutlinedButton(
                        onPressed: () => Navigator.of(context).pushReplacement<void, void>(
                            MaterialPageRoute(
                                builder: (_) => GuardianCustodyPage(
                                    scan: widget.scan, initialSelection: usedID))),
                        child: Text(l.viewSavedGuardian)),
                  if (sending)
                    OutlinedButton.icon(
                        onPressed: busy ? null : () => run(() => copy(saved ? receipt! : reply!)),
                        icon: Icon(copied ? Icons.check : Icons.copy_outlined),
                        label: Text(copied ? l.copiedCopyAgain : l.copyMessage)),
                  if (sending) const Divider(),
                  if (primary != null && usedID == null)
                    FilledButton.icon(
                        onPressed: ready ? next : null,
                        icon: Icon(saved ? Icons.check : Icons.arrow_forward),
                        label: Text(primary))
                  else
                    TextButton(
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: Text(usedID != null ? l.close : l.finishLater)),
                ]),
          ),
        ));
  }
}
