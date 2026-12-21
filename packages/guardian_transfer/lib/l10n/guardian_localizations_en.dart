// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'guardian_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class GuardianLocalizationsEn extends GuardianLocalizations {
  GuardianLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get scanQrCode => 'Scan QR code';

  @override
  String get openQrImage => 'Open QR image';

  @override
  String get pasteFromClipboard => 'Paste from clipboard';

  @override
  String get compareReplyCodeTitle => 'Compare the reply code';

  @override
  String get verifyWithContactTitle => 'Verify with your contact';

  @override
  String get cancel => 'Cancel';

  @override
  String get codesMatch => 'Codes match';

  @override
  String get done => 'Done';

  @override
  String get requestAnotherGuardian => 'Request another Guardian';

  @override
  String get separateRequestPerGuardian => 'Use a separate request for each Guardian.';

  @override
  String get showPendingQrAgain => 'Show pending QR again';

  @override
  String get recoveryRequest => 'Recovery request';

  @override
  String get couldNotSavePlace =>
      'Could not save your place. You can reopen the message from the next step.';

  @override
  String get couldNotDisplayMessage => 'Could not display the message. Reopen it to try again.';

  @override
  String get qrUnavailable => 'QR unavailable. You can still copy this message.';

  @override
  String get replyCode => 'Reply code';

  @override
  String get deliveryCode => 'Delivery code';

  @override
  String get verificationCode => 'Verification code';

  @override
  String get keepCupcakeOffline =>
      'To keep Cupcake offline, photograph this QR with a separate phone.';

  @override
  String get shareLink => 'Share link';

  @override
  String get couldNotShareLink => 'Could not share the link. Try Copy link.';

  @override
  String get copyMessage => 'Copy message';

  @override
  String get copyLink => 'Copy link';

  @override
  String get copiedToClipboard => 'Copied to clipboard';

  @override
  String get couldNotCopy => 'Could not copy. Try again.';

  @override
  String get openInCupcake => 'Open in Cupcake';

  @override
  String get couldNotOpenCupcake => 'Could not open Cupcake. Check that it is installed.';

  @override
  String get shareQrImage => 'Share QR image';

  @override
  String get couldNotShareQrImage => 'Could not share the QR image.';

  @override
  String get checkRecoveryRequestError =>
      'Check that this is a recovery request from the original owner and try again.';

  @override
  String get couldNotCompleteAction =>
      'Could not complete this action. Check your device passcode and try again.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Compare this code with $name in person or on a separate trusted call. Return a Guardian only to its original owner: anyone who collects enough Guardians can take the wallet.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Encrypted Guardian for recovery';

  @override
  String deleteGuardianTitle(String name) {
    return 'Delete the Guardian for $name?';
  }

  @override
  String get deleteGuardianWarning =>
      'The owner may need this copy to recover their wallet. Check with them before deleting it.';

  @override
  String get keepGuardian => 'Keep Guardian';

  @override
  String get deleteFromDevice => 'Delete from this device';

  @override
  String get custodyReceipt => 'Custody receipt';

  @override
  String importedOn(String date) {
    return 'Imported · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Get a recovery request from the owner';

  @override
  String get getRecoveryRequestInstructions =>
      'Ask the original owner to choose Request Guardian from Cupcake in Cake Wallet. When they send their recovery request, paste it here or scan their QR. You will compare a code before returning an encrypted copy.';

  @override
  String get pasteRecoveryRequest => 'Paste recovery request';

  @override
  String get scanRecoveryRequest => 'Scan recovery request';

  @override
  String get savedGuardianInstructions =>
      'Saved on this device. Keep this Guardian until the owner needs it to recover their wallet.';

  @override
  String get returnToOwner => 'Return to owner';

  @override
  String get showCustodyReceipt => 'Show custody receipt';

  @override
  String get returnGuardian => 'Return Guardian';

  @override
  String get guardianDetails => 'Guardian details';

  @override
  String get offlineGuardians => 'Offline Guardians';

  @override
  String get receiveFromCakeWallet => 'Receive from Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Use the invitation or encrypted Guardian the owner sent you.';

  @override
  String get setUpGuardian => 'Set up a Guardian';

  @override
  String inProgressCount(int count) {
    return 'In Progress ($count)';
  }

  @override
  String get expiredSetup => 'Expired setup';

  @override
  String get continueGuardianSetup => 'Continue Guardian setup';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Reply $code\nCreated · $created\nExpires · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Reply $code\nCreated · $created\nExpired · $expires';
  }

  @override
  String get savedGuardians => 'Saved Guardians';

  @override
  String get noSavedGuardians => 'Guardians you keep for other people will appear here.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Imported · $date\nBackup $id';
  }

  @override
  String get dateNotRecorded => 'Date not recorded';

  @override
  String invitationExpiresDates(String created, String expires) {
    return 'Invitation created · $created UTC\nInvitation expires · $expires';
  }

  @override
  String invitationExpiredDates(String created, String expires) {
    return 'Invitation created · $created UTC\nInvitation expired · $expires';
  }

  @override
  String get errorInvitationExpired =>
      'This invitation has expired. Ask the owner for a new invitation in Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Already imported. Open this Guardian in Saved Guardians to show its receipt.';

  @override
  String get errorWrongDevice =>
      'No matching reply on this device. Open the delivery in the Cupcake that created the reply.';

  @override
  String get errorWrongInvitation =>
      'This delivery belongs to a different invitation. Ask for the Guardian encrypted for this reply.';

  @override
  String get errorSameBackup =>
      'Cupcake already holds a Guardian from this backup. The existing Guardian is safe. Use a different custodian for another share.';

  @override
  String get errorAuthentication =>
      'Device verification did not finish. Unlock the iPhone and try again.';

  @override
  String get errorStorage =>
      'Cupcake could not access its protected storage. Unlock the iPhone and retry.';

  @override
  String get errorInvalidMessage =>
      'This message could not be verified. Ask the owner to share the original message again.';

  @override
  String get errorDeviceOperation =>
      'The device could not complete the operation. Unlock the iPhone and retry.';

  @override
  String get errorCouldNotSave =>
      'Could not save this Guardian. Check your passcode and try again.';

  @override
  String get errorCheckLink =>
      'Check the link or QR from Cake Wallet. The delivery must match this Cupcake invitation.';

  @override
  String get errorExpectDelivery =>
      'Ask the owner for the encrypted Guardian created with your reply.';

  @override
  String get errorAlreadyImportedGuardian => 'This Guardian has already been imported.';

  @override
  String get errorCopyOrShowQr => 'Could not copy. Try again or show the QR to the owner.';

  @override
  String get stepInvitation => 'Guardian custody invitation';

  @override
  String get stepReply => 'Reply to Cake Wallet';

  @override
  String get stepDelivery => 'Receive the encrypted Guardian';

  @override
  String get stepVerify => 'Verify and save Guardian';

  @override
  String get stepSaved => 'Guardian saved';

  @override
  String get createReply => 'Create reply';

  @override
  String get continueAction => 'Continue';

  @override
  String get saveGuardian => 'Save Guardian';

  @override
  String get guardianSetup => 'Guardian setup';

  @override
  String get savedOnThisDevice => 'Saved on this device';

  @override
  String get setupComplete => 'Setup complete';

  @override
  String stepOfFour(int step) {
    return 'Step $step of 4';
  }

  @override
  String get existingGuardian => 'Existing Guardian';

  @override
  String get sendReceiptInstructions =>
      'Send this receipt to the owner so Cake Wallet can confirm custody.';

  @override
  String get sendReplyInstructions =>
      'Send your reply to the owner or show them this QR. Compare the code on a trusted call or in person.';

  @override
  String get openInvitationInstructions =>
      'Open, paste or scan the invitation from the wallet owner.';

  @override
  String get createReplyInstructions =>
      'Create a reply so the owner can encrypt a Guardian for this Cupcake.';

  @override
  String get waitForDeliveryInstructions =>
      'Wait for the owner to send the encrypted Guardian. Open their link, paste it here or scan their QR.';

  @override
  String get replyCodeCompareWithCake => 'Reply code · compare with Cake Wallet';

  @override
  String get pasteLink => 'Paste link';

  @override
  String get showReplyAgain => 'Show reply again';

  @override
  String get matchDeliveryCodeInstructions =>
      'Match the Delivery code on the owner’s Cake Wallet, in person or on a separate trusted call.';

  @override
  String validUntil(String date) {
    return 'Valid until · $date';
  }

  @override
  String get theCodesMatch => 'The codes match';

  @override
  String get localNameLabel => 'Local name for the owner or wallet';

  @override
  String get viewSavedGuardian => 'View saved Guardian';

  @override
  String get copiedCopyAgain => 'Copied · Copy again';

  @override
  String get close => 'Close';

  @override
  String get finishLater => 'Finish later';

  @override
  String get nearbyShare => 'Share nearby';

  @override
  String get nearbyReceive => 'Receive nearby';

  @override
  String get nearbySearching => 'Looking for the other phone';

  @override
  String get nearbySearchingHintSend =>
      'Ask your contact to open Cupcake and choose Receive nearby.';

  @override
  String get nearbySearchingHintReceive => 'Ask the owner to choose Share nearby in Cake Wallet.';

  @override
  String get nearbyFound => 'Touch the phones together';

  @override
  String get nearbyFoundHint => 'Gently tap the tops of both phones together.';

  @override
  String get nearbyConnectManually => 'Connect without touching';

  @override
  String get nearbyLinking => 'Connecting securely…';

  @override
  String get nearbyVerifyTitle => 'Do both phones show the same symbols?';

  @override
  String get nearbyVerifyHint =>
      'Confirm only if the symbols are identical on both screens. If they differ, someone may be trying to intercept the Guardian.';

  @override
  String get nearbyCodesMatch => 'They match';

  @override
  String get nearbyCodesDiffer => 'They don\'t match';

  @override
  String get nearbyWaitingForOther => 'Waiting for the other phone to confirm…';

  @override
  String get nearbyWorkingSend => 'Sending the encrypted Guardian…';

  @override
  String get nearbyWorkingReceive => 'Saving the Guardian…';

  @override
  String get nearbyDoneSend => 'Saved in Cupcake';

  @override
  String get nearbyDoneSendHint => 'Cupcake saved the Guardian and returned its receipt.';

  @override
  String get nearbyDoneReceive => 'Guardian saved successfully';

  @override
  String get nearbyDoneReceiveHint => 'Keep it until the owner needs it to recover their wallet.';

  @override
  String get nearbyNameTitle => 'Who is this Guardian for?';

  @override
  String get nearbyFailedTimeout => 'The phones took too long. Try again.';

  @override
  String get nearbyFailedCancelled => 'Sharing was cancelled.';

  @override
  String get nearbyFailedMismatch => 'The symbols didn\'t match, so nothing was shared.';

  @override
  String get nearbyFailedTampered => 'The connection was not secure, so nothing was shared.';

  @override
  String get nearbyFailedProtocol =>
      'The other phone sent something unexpected. Update both apps and try again.';

  @override
  String get nearbyFailedWrongPurpose => 'The other phone is not ready to receive a Guardian.';

  @override
  String get nearbyFailedOperation =>
      'The Guardian could not be shared. Check the device authentication and try again.';

  @override
  String get nearbyFailedDisconnected =>
      'The other phone disconnected. Keep both apps open and try again.';

  @override
  String get nearbyFailedSameBackup =>
      'This Cupcake already holds a Guardian of this wallet. Each custodian keeps one; choose another custodian.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'Device verification on the other phone did not finish. Try again.';
}
