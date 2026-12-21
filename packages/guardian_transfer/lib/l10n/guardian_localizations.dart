import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'guardian_localizations_de.dart';
import 'guardian_localizations_en.dart';
import 'guardian_localizations_es.dart';
import 'guardian_localizations_fr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of GuardianLocalizations
/// returned by `GuardianLocalizations.of(context)`.
///
/// Applications need to include `GuardianLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/guardian_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: GuardianLocalizations.localizationsDelegates,
///   supportedLocales: GuardianLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the GuardianLocalizations.supportedLocales
/// property.
abstract class GuardianLocalizations {
  GuardianLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static GuardianLocalizations? of(BuildContext context) {
    return Localizations.of<GuardianLocalizations>(context, GuardianLocalizations);
  }

  static const LocalizationsDelegate<GuardianLocalizations> delegate =
      _GuardianLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr')
  ];

  /// No description provided for @scanQrCode.
  ///
  /// In en, this message translates to:
  /// **'Scan QR code'**
  String get scanQrCode;

  /// No description provided for @openQrImage.
  ///
  /// In en, this message translates to:
  /// **'Open QR image'**
  String get openQrImage;

  /// No description provided for @pasteFromClipboard.
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get pasteFromClipboard;

  /// No description provided for @compareReplyCodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Compare the reply code'**
  String get compareReplyCodeTitle;

  /// No description provided for @verifyWithContactTitle.
  ///
  /// In en, this message translates to:
  /// **'Verify with your contact'**
  String get verifyWithContactTitle;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @codesMatch.
  ///
  /// In en, this message translates to:
  /// **'Codes match'**
  String get codesMatch;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @requestAnotherGuardian.
  ///
  /// In en, this message translates to:
  /// **'Request another Guardian'**
  String get requestAnotherGuardian;

  /// No description provided for @separateRequestPerGuardian.
  ///
  /// In en, this message translates to:
  /// **'Use a separate request for each Guardian.'**
  String get separateRequestPerGuardian;

  /// No description provided for @showPendingQrAgain.
  ///
  /// In en, this message translates to:
  /// **'Show pending QR again'**
  String get showPendingQrAgain;

  /// No description provided for @recoveryRequest.
  ///
  /// In en, this message translates to:
  /// **'Recovery request'**
  String get recoveryRequest;

  /// No description provided for @couldNotSavePlace.
  ///
  /// In en, this message translates to:
  /// **'Could not save your place. You can reopen the message from the next step.'**
  String get couldNotSavePlace;

  /// No description provided for @couldNotDisplayMessage.
  ///
  /// In en, this message translates to:
  /// **'Could not display the message. Reopen it to try again.'**
  String get couldNotDisplayMessage;

  /// No description provided for @qrUnavailable.
  ///
  /// In en, this message translates to:
  /// **'QR unavailable. You can still copy this message.'**
  String get qrUnavailable;

  /// No description provided for @replyCode.
  ///
  /// In en, this message translates to:
  /// **'Reply code'**
  String get replyCode;

  /// No description provided for @deliveryCode.
  ///
  /// In en, this message translates to:
  /// **'Delivery code'**
  String get deliveryCode;

  /// No description provided for @verificationCode.
  ///
  /// In en, this message translates to:
  /// **'Verification code'**
  String get verificationCode;

  /// No description provided for @keepCupcakeOffline.
  ///
  /// In en, this message translates to:
  /// **'To keep Cupcake offline, photograph this QR with a separate phone.'**
  String get keepCupcakeOffline;

  /// No description provided for @shareLink.
  ///
  /// In en, this message translates to:
  /// **'Share link'**
  String get shareLink;

  /// No description provided for @couldNotShareLink.
  ///
  /// In en, this message translates to:
  /// **'Could not share the link. Try Copy link.'**
  String get couldNotShareLink;

  /// No description provided for @copyMessage.
  ///
  /// In en, this message translates to:
  /// **'Copy message'**
  String get copyMessage;

  /// No description provided for @copyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get copyLink;

  /// No description provided for @copiedToClipboard.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copiedToClipboard;

  /// No description provided for @couldNotCopy.
  ///
  /// In en, this message translates to:
  /// **'Could not copy. Try again.'**
  String get couldNotCopy;

  /// No description provided for @openInCupcake.
  ///
  /// In en, this message translates to:
  /// **'Open in Cupcake'**
  String get openInCupcake;

  /// No description provided for @couldNotOpenCupcake.
  ///
  /// In en, this message translates to:
  /// **'Could not open Cupcake. Check that it is installed.'**
  String get couldNotOpenCupcake;

  /// No description provided for @shareQrImage.
  ///
  /// In en, this message translates to:
  /// **'Share QR image'**
  String get shareQrImage;

  /// No description provided for @couldNotShareQrImage.
  ///
  /// In en, this message translates to:
  /// **'Could not share the QR image.'**
  String get couldNotShareQrImage;

  /// No description provided for @checkRecoveryRequestError.
  ///
  /// In en, this message translates to:
  /// **'Check that this is a recovery request from the original owner and try again.'**
  String get checkRecoveryRequestError;

  /// No description provided for @couldNotCompleteAction.
  ///
  /// In en, this message translates to:
  /// **'Could not complete this action. Check your device passcode and try again.'**
  String get couldNotCompleteAction;

  /// No description provided for @verifyRecoveryRequestPrompt.
  ///
  /// In en, this message translates to:
  /// **'Compare this code with {name} in person or on a separate trusted call. Return a Guardian only to its original owner: anyone who collects enough Guardians can take the wallet.'**
  String verifyRecoveryRequestPrompt(String name);

  /// No description provided for @encryptedGuardianForRecovery.
  ///
  /// In en, this message translates to:
  /// **'Encrypted Guardian for recovery'**
  String get encryptedGuardianForRecovery;

  /// No description provided for @deleteGuardianTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete the Guardian for {name}?'**
  String deleteGuardianTitle(String name);

  /// No description provided for @deleteGuardianWarning.
  ///
  /// In en, this message translates to:
  /// **'The owner may need this copy to recover their wallet. Check with them before deleting it.'**
  String get deleteGuardianWarning;

  /// No description provided for @keepGuardian.
  ///
  /// In en, this message translates to:
  /// **'Keep Guardian'**
  String get keepGuardian;

  /// No description provided for @deleteFromDevice.
  ///
  /// In en, this message translates to:
  /// **'Delete from this device'**
  String get deleteFromDevice;

  /// No description provided for @custodyReceipt.
  ///
  /// In en, this message translates to:
  /// **'Custody receipt'**
  String get custodyReceipt;

  /// No description provided for @importedOn.
  ///
  /// In en, this message translates to:
  /// **'Imported · {date}'**
  String importedOn(String date);

  /// No description provided for @getRecoveryRequestTitle.
  ///
  /// In en, this message translates to:
  /// **'Get a recovery request from the owner'**
  String get getRecoveryRequestTitle;

  /// No description provided for @getRecoveryRequestInstructions.
  ///
  /// In en, this message translates to:
  /// **'Ask the original owner to choose Request Guardian from Cupcake in Cake Wallet. When they send their recovery request, paste it here or scan their QR. You will compare a code before returning an encrypted copy.'**
  String get getRecoveryRequestInstructions;

  /// No description provided for @pasteRecoveryRequest.
  ///
  /// In en, this message translates to:
  /// **'Paste recovery request'**
  String get pasteRecoveryRequest;

  /// No description provided for @scanRecoveryRequest.
  ///
  /// In en, this message translates to:
  /// **'Scan recovery request'**
  String get scanRecoveryRequest;

  /// No description provided for @savedGuardianInstructions.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device. Keep this Guardian until the owner needs it to recover their wallet.'**
  String get savedGuardianInstructions;

  /// No description provided for @returnToOwner.
  ///
  /// In en, this message translates to:
  /// **'Return to owner'**
  String get returnToOwner;

  /// No description provided for @showCustodyReceipt.
  ///
  /// In en, this message translates to:
  /// **'Show custody receipt'**
  String get showCustodyReceipt;

  /// No description provided for @returnGuardian.
  ///
  /// In en, this message translates to:
  /// **'Return Guardian'**
  String get returnGuardian;

  /// No description provided for @guardianDetails.
  ///
  /// In en, this message translates to:
  /// **'Guardian details'**
  String get guardianDetails;

  /// No description provided for @offlineGuardians.
  ///
  /// In en, this message translates to:
  /// **'Offline Guardians'**
  String get offlineGuardians;

  /// No description provided for @receiveFromCakeWallet.
  ///
  /// In en, this message translates to:
  /// **'Receive from Cake Wallet'**
  String get receiveFromCakeWallet;

  /// No description provided for @receiveFromCakeWalletInstructions.
  ///
  /// In en, this message translates to:
  /// **'Use the invitation or encrypted Guardian the owner sent you.'**
  String get receiveFromCakeWalletInstructions;

  /// No description provided for @setUpGuardian.
  ///
  /// In en, this message translates to:
  /// **'Set up a Guardian'**
  String get setUpGuardian;

  /// No description provided for @inProgressCount.
  ///
  /// In en, this message translates to:
  /// **'In Progress ({count})'**
  String inProgressCount(int count);

  /// No description provided for @expiredSetup.
  ///
  /// In en, this message translates to:
  /// **'Expired setup'**
  String get expiredSetup;

  /// No description provided for @continueGuardianSetup.
  ///
  /// In en, this message translates to:
  /// **'Continue Guardian setup'**
  String get continueGuardianSetup;

  /// No description provided for @pendingSetupDetails.
  ///
  /// In en, this message translates to:
  /// **'Reply {code}\nCreated · {created}\nExpires · {expires}'**
  String pendingSetupDetails(String code, String created, String expires);

  /// No description provided for @expiredSetupDetails.
  ///
  /// In en, this message translates to:
  /// **'Reply {code}\nCreated · {created}\nExpired · {expires}'**
  String expiredSetupDetails(String code, String created, String expires);

  /// No description provided for @savedGuardians.
  ///
  /// In en, this message translates to:
  /// **'Saved Guardians'**
  String get savedGuardians;

  /// No description provided for @noSavedGuardians.
  ///
  /// In en, this message translates to:
  /// **'Guardians you keep for other people will appear here.'**
  String get noSavedGuardians;

  /// No description provided for @savedGuardianSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Imported · {date}\nBackup {id}'**
  String savedGuardianSubtitle(String date, String id);

  /// No description provided for @dateNotRecorded.
  ///
  /// In en, this message translates to:
  /// **'Date not recorded'**
  String get dateNotRecorded;

  /// No description provided for @invitationExpiresDates.
  ///
  /// In en, this message translates to:
  /// **'Invitation created · {created} UTC\nInvitation expires · {expires}'**
  String invitationExpiresDates(String created, String expires);

  /// No description provided for @invitationExpiredDates.
  ///
  /// In en, this message translates to:
  /// **'Invitation created · {created} UTC\nInvitation expired · {expires}'**
  String invitationExpiredDates(String created, String expires);

  /// No description provided for @errorInvitationExpired.
  ///
  /// In en, this message translates to:
  /// **'This invitation has expired. Ask the owner for a new invitation in Cake Wallet.'**
  String get errorInvitationExpired;

  /// No description provided for @errorAlreadyImported.
  ///
  /// In en, this message translates to:
  /// **'Already imported. Open this Guardian in Saved Guardians to show its receipt.'**
  String get errorAlreadyImported;

  /// No description provided for @errorWrongDevice.
  ///
  /// In en, this message translates to:
  /// **'No matching reply on this device. Open the delivery in the Cupcake that created the reply.'**
  String get errorWrongDevice;

  /// No description provided for @errorWrongInvitation.
  ///
  /// In en, this message translates to:
  /// **'This delivery belongs to a different invitation. Ask for the Guardian encrypted for this reply.'**
  String get errorWrongInvitation;

  /// No description provided for @errorSameBackup.
  ///
  /// In en, this message translates to:
  /// **'Cupcake already holds a Guardian from this backup. The existing Guardian is safe. Use a different custodian for another share.'**
  String get errorSameBackup;

  /// No description provided for @errorAuthentication.
  ///
  /// In en, this message translates to:
  /// **'Device verification did not finish. Unlock the iPhone and try again.'**
  String get errorAuthentication;

  /// No description provided for @errorStorage.
  ///
  /// In en, this message translates to:
  /// **'Cupcake could not access its protected storage. Unlock the iPhone and retry.'**
  String get errorStorage;

  /// No description provided for @errorInvalidMessage.
  ///
  /// In en, this message translates to:
  /// **'This message could not be verified. Ask the owner to share the original message again.'**
  String get errorInvalidMessage;

  /// No description provided for @errorDeviceOperation.
  ///
  /// In en, this message translates to:
  /// **'The device could not complete the operation. Unlock the iPhone and retry.'**
  String get errorDeviceOperation;

  /// No description provided for @errorCouldNotSave.
  ///
  /// In en, this message translates to:
  /// **'Could not save this Guardian. Check your passcode and try again.'**
  String get errorCouldNotSave;

  /// No description provided for @errorCheckLink.
  ///
  /// In en, this message translates to:
  /// **'Check the link or QR from Cake Wallet. The delivery must match this Cupcake invitation.'**
  String get errorCheckLink;

  /// No description provided for @errorExpectDelivery.
  ///
  /// In en, this message translates to:
  /// **'Ask the owner for the encrypted Guardian created with your reply.'**
  String get errorExpectDelivery;

  /// No description provided for @errorAlreadyImportedGuardian.
  ///
  /// In en, this message translates to:
  /// **'This Guardian has already been imported.'**
  String get errorAlreadyImportedGuardian;

  /// No description provided for @errorCopyOrShowQr.
  ///
  /// In en, this message translates to:
  /// **'Could not copy. Try again or show the QR to the owner.'**
  String get errorCopyOrShowQr;

  /// No description provided for @stepInvitation.
  ///
  /// In en, this message translates to:
  /// **'Guardian custody invitation'**
  String get stepInvitation;

  /// No description provided for @stepReply.
  ///
  /// In en, this message translates to:
  /// **'Reply to Cake Wallet'**
  String get stepReply;

  /// No description provided for @stepDelivery.
  ///
  /// In en, this message translates to:
  /// **'Receive the encrypted Guardian'**
  String get stepDelivery;

  /// No description provided for @stepVerify.
  ///
  /// In en, this message translates to:
  /// **'Verify and save Guardian'**
  String get stepVerify;

  /// No description provided for @stepSaved.
  ///
  /// In en, this message translates to:
  /// **'Guardian saved'**
  String get stepSaved;

  /// No description provided for @createReply.
  ///
  /// In en, this message translates to:
  /// **'Create reply'**
  String get createReply;

  /// No description provided for @continueAction.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueAction;

  /// No description provided for @saveGuardian.
  ///
  /// In en, this message translates to:
  /// **'Save Guardian'**
  String get saveGuardian;

  /// No description provided for @guardianSetup.
  ///
  /// In en, this message translates to:
  /// **'Guardian setup'**
  String get guardianSetup;

  /// No description provided for @savedOnThisDevice.
  ///
  /// In en, this message translates to:
  /// **'Saved on this device'**
  String get savedOnThisDevice;

  /// No description provided for @setupComplete.
  ///
  /// In en, this message translates to:
  /// **'Setup complete'**
  String get setupComplete;

  /// No description provided for @stepOfFour.
  ///
  /// In en, this message translates to:
  /// **'Step {step} of 4'**
  String stepOfFour(int step);

  /// No description provided for @existingGuardian.
  ///
  /// In en, this message translates to:
  /// **'Existing Guardian'**
  String get existingGuardian;

  /// No description provided for @sendReceiptInstructions.
  ///
  /// In en, this message translates to:
  /// **'Send this receipt to the owner so Cake Wallet can confirm custody.'**
  String get sendReceiptInstructions;

  /// No description provided for @sendReplyInstructions.
  ///
  /// In en, this message translates to:
  /// **'Send your reply to the owner or show them this QR. Compare the code on a trusted call or in person.'**
  String get sendReplyInstructions;

  /// No description provided for @openInvitationInstructions.
  ///
  /// In en, this message translates to:
  /// **'Open, paste or scan the invitation from the wallet owner.'**
  String get openInvitationInstructions;

  /// No description provided for @createReplyInstructions.
  ///
  /// In en, this message translates to:
  /// **'Create a reply so the owner can encrypt a Guardian for this Cupcake.'**
  String get createReplyInstructions;

  /// No description provided for @waitForDeliveryInstructions.
  ///
  /// In en, this message translates to:
  /// **'Wait for the owner to send the encrypted Guardian. Open their link, paste it here or scan their QR.'**
  String get waitForDeliveryInstructions;

  /// No description provided for @replyCodeCompareWithCake.
  ///
  /// In en, this message translates to:
  /// **'Reply code · compare with Cake Wallet'**
  String get replyCodeCompareWithCake;

  /// No description provided for @pasteLink.
  ///
  /// In en, this message translates to:
  /// **'Paste link'**
  String get pasteLink;

  /// No description provided for @showReplyAgain.
  ///
  /// In en, this message translates to:
  /// **'Show reply again'**
  String get showReplyAgain;

  /// No description provided for @matchDeliveryCodeInstructions.
  ///
  /// In en, this message translates to:
  /// **'Match the Delivery code on the owner’s Cake Wallet, in person or on a separate trusted call.'**
  String get matchDeliveryCodeInstructions;

  /// No description provided for @validUntil.
  ///
  /// In en, this message translates to:
  /// **'Valid until · {date}'**
  String validUntil(String date);

  /// No description provided for @theCodesMatch.
  ///
  /// In en, this message translates to:
  /// **'The codes match'**
  String get theCodesMatch;

  /// No description provided for @localNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Local name for the owner or wallet'**
  String get localNameLabel;

  /// No description provided for @viewSavedGuardian.
  ///
  /// In en, this message translates to:
  /// **'View saved Guardian'**
  String get viewSavedGuardian;

  /// No description provided for @copiedCopyAgain.
  ///
  /// In en, this message translates to:
  /// **'Copied · Copy again'**
  String get copiedCopyAgain;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @finishLater.
  ///
  /// In en, this message translates to:
  /// **'Finish later'**
  String get finishLater;

  /// No description provided for @nearbyShare.
  ///
  /// In en, this message translates to:
  /// **'Share nearby'**
  String get nearbyShare;

  /// No description provided for @nearbyReceive.
  ///
  /// In en, this message translates to:
  /// **'Receive nearby'**
  String get nearbyReceive;

  /// No description provided for @nearbySearching.
  ///
  /// In en, this message translates to:
  /// **'Looking for the other phone'**
  String get nearbySearching;

  /// No description provided for @nearbySearchingHintSend.
  ///
  /// In en, this message translates to:
  /// **'Ask your contact to open Cupcake and choose Receive nearby.'**
  String get nearbySearchingHintSend;

  /// No description provided for @nearbySearchingHintReceive.
  ///
  /// In en, this message translates to:
  /// **'Ask the owner to choose Share nearby in Cake Wallet.'**
  String get nearbySearchingHintReceive;

  /// No description provided for @nearbyFound.
  ///
  /// In en, this message translates to:
  /// **'Touch the phones together'**
  String get nearbyFound;

  /// No description provided for @nearbyFoundHint.
  ///
  /// In en, this message translates to:
  /// **'Gently tap the tops of both phones together.'**
  String get nearbyFoundHint;

  /// No description provided for @nearbyConnectManually.
  ///
  /// In en, this message translates to:
  /// **'Connect without touching'**
  String get nearbyConnectManually;

  /// No description provided for @nearbyLinking.
  ///
  /// In en, this message translates to:
  /// **'Connecting securely…'**
  String get nearbyLinking;

  /// No description provided for @nearbyVerifyTitle.
  ///
  /// In en, this message translates to:
  /// **'Do both phones show the same symbols?'**
  String get nearbyVerifyTitle;

  /// No description provided for @nearbyVerifyHint.
  ///
  /// In en, this message translates to:
  /// **'Confirm only if the symbols are identical on both screens. If they differ, someone may be trying to intercept the Guardian.'**
  String get nearbyVerifyHint;

  /// No description provided for @nearbyCodesMatch.
  ///
  /// In en, this message translates to:
  /// **'They match'**
  String get nearbyCodesMatch;

  /// No description provided for @nearbyCodesDiffer.
  ///
  /// In en, this message translates to:
  /// **'They don\'t match'**
  String get nearbyCodesDiffer;

  /// No description provided for @nearbyWaitingForOther.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the other phone to confirm…'**
  String get nearbyWaitingForOther;

  /// No description provided for @nearbyWorkingSend.
  ///
  /// In en, this message translates to:
  /// **'Sending the encrypted Guardian…'**
  String get nearbyWorkingSend;

  /// No description provided for @nearbyWorkingReceive.
  ///
  /// In en, this message translates to:
  /// **'Saving the Guardian…'**
  String get nearbyWorkingReceive;

  /// No description provided for @nearbyDoneSend.
  ///
  /// In en, this message translates to:
  /// **'Saved in Cupcake'**
  String get nearbyDoneSend;

  /// No description provided for @nearbyDoneSendHint.
  ///
  /// In en, this message translates to:
  /// **'Cupcake saved the Guardian and returned its receipt.'**
  String get nearbyDoneSendHint;

  /// No description provided for @nearbyDoneReceive.
  ///
  /// In en, this message translates to:
  /// **'Guardian saved successfully'**
  String get nearbyDoneReceive;

  /// No description provided for @nearbyDoneReceiveHint.
  ///
  /// In en, this message translates to:
  /// **'Keep it until the owner needs it to recover their wallet.'**
  String get nearbyDoneReceiveHint;

  /// No description provided for @nearbyNameTitle.
  ///
  /// In en, this message translates to:
  /// **'Who is this Guardian for?'**
  String get nearbyNameTitle;

  /// No description provided for @nearbyFailedTimeout.
  ///
  /// In en, this message translates to:
  /// **'The phones took too long. Try again.'**
  String get nearbyFailedTimeout;

  /// No description provided for @nearbyFailedCancelled.
  ///
  /// In en, this message translates to:
  /// **'Sharing was cancelled.'**
  String get nearbyFailedCancelled;

  /// No description provided for @nearbyFailedMismatch.
  ///
  /// In en, this message translates to:
  /// **'The symbols didn\'t match, so nothing was shared.'**
  String get nearbyFailedMismatch;

  /// No description provided for @nearbyFailedTampered.
  ///
  /// In en, this message translates to:
  /// **'The connection was not secure, so nothing was shared.'**
  String get nearbyFailedTampered;

  /// No description provided for @nearbyFailedProtocol.
  ///
  /// In en, this message translates to:
  /// **'The other phone sent something unexpected. Update both apps and try again.'**
  String get nearbyFailedProtocol;

  /// No description provided for @nearbyFailedWrongPurpose.
  ///
  /// In en, this message translates to:
  /// **'The other phone is not ready to receive a Guardian.'**
  String get nearbyFailedWrongPurpose;

  /// No description provided for @nearbyFailedOperation.
  ///
  /// In en, this message translates to:
  /// **'The Guardian could not be shared. Check the device authentication and try again.'**
  String get nearbyFailedOperation;

  /// No description provided for @nearbyFailedDisconnected.
  ///
  /// In en, this message translates to:
  /// **'The other phone disconnected. Keep both apps open and try again.'**
  String get nearbyFailedDisconnected;

  /// No description provided for @nearbyFailedSameBackup.
  ///
  /// In en, this message translates to:
  /// **'This Cupcake already holds a Guardian of this wallet. Each custodian keeps one; choose another custodian.'**
  String get nearbyFailedSameBackup;

  /// No description provided for @nearbyFailedPeerAuthentication.
  ///
  /// In en, this message translates to:
  /// **'Device verification on the other phone did not finish. Try again.'**
  String get nearbyFailedPeerAuthentication;
}

class _GuardianLocalizationsDelegate extends LocalizationsDelegate<GuardianLocalizations> {
  const _GuardianLocalizationsDelegate();

  @override
  Future<GuardianLocalizations> load(Locale locale) {
    return SynchronousFuture<GuardianLocalizations>(lookupGuardianLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['de', 'en', 'es', 'fr'].contains(locale.languageCode);

  @override
  bool shouldReload(_GuardianLocalizationsDelegate old) => false;
}

GuardianLocalizations lookupGuardianLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return GuardianLocalizationsDe();
    case 'en':
      return GuardianLocalizationsEn();
    case 'es':
      return GuardianLocalizationsEs();
    case 'fr':
      return GuardianLocalizationsFr();
  }

  throw FlutterError(
      'GuardianLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
