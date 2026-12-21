part of "guardian_transfer.dart";

/// Binds a nearby session to Guardian custody. A session paired for another
/// purpose cannot carry these messages.
const guardianCustodyPurpose = "cake.guardian.custody/1";

/// Cake Wallet operations for handing one Guardian to a nearby Cupcake.
abstract interface class GuardianNearbySender {
  /// A fresh invitation for this Guardian, recorded in the roster.
  Future<String> createOffer();

  /// The Guardian sealed with HPKE to the custodian key in [reply]. Requires
  /// device owner authentication.
  Future<String> seal(String reply);

  /// Verifies the custody receipt and marks the Guardian delivered.
  Future<void> confirmReceipt(String receipt);
}

/// Error codes the custodian reports to the owner over the verified channel.
const _reportedCodes = {
  "sameBackup", "alreadyImported", "authentication", "expired", "wrongDevice", "storage",
  "invalid", "deviceOperation",
};

String _packet(Map<String, Object?> message, String key, String type) {
  final value = message[key];
  if (value is! String || value.length > 2200 || !value.startsWith("cake-guardian.1.$type.")) {
    throw const NearbyException(NearbyFailure.protocol);
  }
  return value;
}

/// Guardian custody over a verified nearby channel. The packets are the same
/// HPKE packets as the copy/QR flow, so the Guardian stays end-to-end
/// encrypted to the custodian's Secure Enclave key inside the nearby channel.
abstract final class GuardianNearby {
  static Future<bool> get available async =>
      NearbyIosTransport.supported && await GuardianTransfer.available;

  /// The next message, which must be [type], unless Cupcake reported an
  /// error instead: the owner then sees Cupcake's reason.
  static Future<Map<String, Object?>> _expect(NearbyVerifiedChannel channel, String type) async {
    final message = await channel.receive();
    if (message["t"] == "error") {
      final code = message["code"];
      if (code is! String || !_reportedCodes.contains(code)) {
        throw const NearbyException(NearbyFailure.protocol);
      }
      throw NearbyException(NearbyFailure.operation, detail: "peer:$code");
    }
    if (message["t"] != type) throw const NearbyException(NearbyFailure.protocol);
    return message;
  }

  /// Runs a device operation; a platform error becomes a failure with its
  /// code, so the user sees the actual reason.
  static Future<T> _device<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on PlatformException catch (error) {
      throw NearbyException(NearbyFailure.operation,
          detail: _reportedCodes.contains(error.code) ? error.code : "deviceOperation");
    }
  }

  /// Cake Wallet side.
  static Future<void> send(NearbyVerifiedChannel channel, GuardianNearbySender ops,
      {void Function()? onLastMessage}) async {
    final offer = await _device(ops.createOffer);
    await channel.send({"t": "offer", "offer": offer});
    final reply = _packet(await _expect(channel, "reply"), "reply", "custody-key");
    final deposit = await _device(() => ops.seal(reply));
    await channel.send({"t": "deposit", "deposit": deposit});
    // From here an error Cupcake reports, such as `sameBackup`, cannot be
    // told apart from a custodian that kept the deposit: the Guardian stays
    // recorded as sealed to this custodian, as when the exchange stops.
    final receipt = _packet(await _expect(channel, "receipt"), "receipt", "receipt");
    await _device(() => ops.confirmReceipt(receipt));
    // 'done' is the last message: Cupcake closing right after is the normal end.
    onLastMessage?.call();
    await channel.send({"t": "done"});
  }

  /// Cupcake side. [name] is the custodian's local name for the owner.
  static Future<void> receive(NearbyVerifiedChannel channel,
      {required String name, void Function()? onLastMessage}) async {
    final offer = _packet(await channel.receive("offer"), "offer", "offer");
    String? reply;
    // A device error is reported to Cake Wallet before this side stops, so
    // both phones show the real reason.
    Future<T> device<T>(Future<T> Function() operation) async {
      try {
        return await operation();
      } on PlatformException catch (error) {
        final code = _reportedCodes.contains(error.code) ? error.code : "deviceOperation";
        await channel.send({"t": "error", "code": code}).catchError((Object _) {});
        throw NearbyException(NearbyFailure.operation, detail: code);
      }
    }

    try {
      reply = await device(() => GuardianTransfer.call<String>("answerOffer", {"text": offer}));
      await channel.send({"t": "reply", "reply": reply});
      final deposit = _packet(await channel.receive("deposit"), "deposit", "deposit-reply");
      final receipt = await device(() => GuardianTransfer.call<String>(
          "accept", {"text": deposit, "name": name, "purpose": "deposit"}));
      reply = null;
      GuardianTransfer._custodyChanged.value++;
      // From here Cake may close as soon as it has the receipt.
      onLastMessage?.call();
      await channel.send({"t": "receipt", "receipt": receipt});
      try {
        await channel.receive("done");
      } on NearbyException catch (error) {
        // The Guardian is stored and the receipt sent: a 'done' that never
        // arrives because Cake already left is still a delivery.
        if (error.failure != NearbyFailure.disconnected &&
            error.failure != NearbyFailure.cancelled) {
          rethrow;
        }
      }
    } finally {
      // An interrupted exchange must not leave a resumable setup behind.
      final pending = reply;
      if (pending != null) {
        await GuardianTransfer.channel.invokeMethod<void>(
            "setupProgress", {"text": pending, "pause": true}).catchError((Object _) {});
      }
    }
  }

  static NearbyLabels labels(BuildContext context, {required bool sending}) {
    final l = guardianStrings(context);
    return NearbyLabels(
      searching: l.nearbySearching,
      searchingHint: sending ? l.nearbySearchingHintSend : l.nearbySearchingHintReceive,
      found: l.nearbyFound,
      foundHint: l.nearbyFoundHint,
      connectManually: l.nearbyConnectManually,
      linking: l.nearbyLinking,
      verifyTitle: l.nearbyVerifyTitle,
      verifyHint: l.nearbyVerifyHint,
      codesMatch: l.nearbyCodesMatch,
      codesDiffer: l.nearbyCodesDiffer,
      waitingForOther: l.nearbyWaitingForOther,
      working: sending ? l.nearbyWorkingSend : l.nearbyWorkingReceive,
      done: sending ? l.nearbyDoneSend : l.nearbyDoneReceive,
      doneHint: sending ? l.nearbyDoneSendHint : l.nearbyDoneReceiveHint,
      close: l.done,
      cancel: l.cancel,
      failure: (failure, detail) {
        final fromPeer = detail != null && detail.startsWith("peer:");
        final code = fromPeer ? detail.substring(5) : detail;
        return switch (code) {
          "sameBackup" => sending ? l.nearbyFailedSameBackup : l.errorSameBackup,
          "alreadyImported" => sending ? l.nearbyFailedSameBackup : l.errorAlreadyImportedGuardian,
          "authentication" => fromPeer ? l.nearbyFailedPeerAuthentication : l.errorAuthentication,
          "expired" => l.errorInvitationExpired,
          "storage" => l.errorStorage,
          _ => _failure(l, failure),
        };
      },
    );
  }

  static String _failure(GuardianLocalizations l, NearbyFailure failure) => switch (failure) {
        NearbyFailure.timeout => l.nearbyFailedTimeout,
        NearbyFailure.cancelled => l.nearbyFailedCancelled,
        NearbyFailure.mismatch => l.nearbyFailedMismatch,
        NearbyFailure.tampered => l.nearbyFailedTampered,
        NearbyFailure.protocol => l.nearbyFailedProtocol,
        NearbyFailure.wrongPurpose => l.nearbyFailedWrongPurpose,
        NearbyFailure.operation => l.nearbyFailedOperation,
        NearbyFailure.disconnected => l.nearbyFailedDisconnected,
      };

  static Future<bool> _present(BuildContext context, NearbyRole role,
      Future<void> Function(NearbyVerifiedChannel, NearbySession) protocol) async {
    // One session for the whole interaction: pageBuilder runs again on any
    // rebuild of the navigator, and a session made there would be replaced
    // by an idle one that the cancel and code buttons would then talk to.
    final session = NearbySession(role: role, purpose: guardianCustodyPurpose);
    final completed = await Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, _, __) => NearbyExperience(
        session: session,
        labels: labels(context, sending: role == NearbyRole.initiator),
        // Cake Wallet sends, Cupcake receives: each starts with its own mark
        // and ends with the other's.
        brand: role == NearbyRole.initiator ? cakeWalletNearbyBrand : cupcakeNearbyBrand,
        peerBrand: role == NearbyRole.initiator ? cupcakeNearbyBrand : cakeWalletNearbyBrand,
        protocol: (channel) => protocol(channel, session),
        onFinished: (done) => Navigator.of(context).pop(done),
      ),
      transitionsBuilder: (context, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: ScaleTransition(
          scale: Tween(begin: 1.04, end: 1.0)
              .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ));
    return completed == true;
  }

  /// Cake Wallet: share one Guardian with a Cupcake held next to this phone.
  static Future<bool> share(BuildContext context, GuardianNearbySender ops) =>
      _present(context, NearbyRole.initiator,
          (channel, session) => send(channel, ops, onLastMessage: session.expectClose));

  /// Cupcake: receive a Guardian from a Cake Wallet held next to this phone.
  static Future<bool> receiveInteractive(BuildContext context) async {
    final name = await _askName(context);
    if (name == null || !context.mounted) return false;
    return _present(context, NearbyRole.responder,
        (channel, session) =>
            receive(channel, name: name, onLastMessage: session.expectClose));
  }

  /// The trimmed local name, or null when it is empty or longer than 64
  /// characters. Characters are grapheme clusters, as the field's maxLength
  /// and both native adapters count them (String.length counts UTF-16 units).
  @visibleForTesting
  static String? acceptedName(String text) {
    final value = text.trim();
    return value.isNotEmpty && value.characters.length <= 64 ? value : null;
  }

  static Future<String?> _askName(BuildContext context) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (dialog) {
          final l = guardianStrings(dialog);
          void submit() {
            final value = acceptedName(controller.text);
            if (value != null) Navigator.pop(dialog, value);
          }

          return AlertDialog(
            title: Text(l.nearbyNameTitle),
            content: TextField(
              controller: controller,
              autofocus: true,
              maxLength: 64,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(labelText: l.localNameLabel),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog), child: Text(l.cancel)),
              FilledButton(onPressed: submit, child: Text(l.continueAction)),
            ],
          );
        },
      );
    } finally {
      // The dialog has finished its exit animation when showDialog returns.
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }
}

// The three brand colors shared by Cake Wallet and Cupcake.
const _guardianPalette = [Color(0xFFFFB52E), Color(0xFF45AEFF), Color(0xFFFF6A1A)];

/// Cake Wallet: its mark on the app's dark plum background.
const cakeWalletNearbyBrand = NearbyBrand(
  logo: "assets/nearby_cake_wallet.png",
  logoPackage: "guardian_transfer",
  palette: _guardianPalette,
  background: Color(0xFF131117),
  glow: Color(0xFF4A3F57),
);

/// Cupcake: its mark on the app's dark blue background.
const cupcakeNearbyBrand = NearbyBrand(
  logo: "assets/nearby_cupcake.png",
  logoPackage: "guardian_transfer",
  palette: _guardianPalette,
  background: Color(0xFF111A2E),
  glow: Color(0xFF2A3E73),
);
