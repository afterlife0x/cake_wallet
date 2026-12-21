// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'guardian_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class GuardianLocalizationsDe extends GuardianLocalizations {
  GuardianLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get scanQrCode => 'QR-Code scannen';

  @override
  String get openQrImage => 'QR-Bild öffnen';

  @override
  String get pasteFromClipboard => 'Aus der Zwischenablage einfügen';

  @override
  String get compareReplyCodeTitle => 'Vergleichen Sie den Antwortcode';

  @override
  String get verifyWithContactTitle => 'Überprüfen Sie dies mit Ihrem Ansprechpartner';

  @override
  String get cancel => 'Stornieren';

  @override
  String get codesMatch => 'Codes stimmen überein';

  @override
  String get done => 'Erledigt';

  @override
  String get requestAnotherGuardian => 'Fordern Sie einen anderen Wächter an';

  @override
  String get separateRequestPerGuardian => 'Verwenden Sie für jeden Wächter eine separate Anfrage.';

  @override
  String get showPendingQrAgain => 'Ausstehende QR erneut anzeigen';

  @override
  String get recoveryRequest => 'Wiederherstellungsantrag';

  @override
  String get couldNotSavePlace =>
      'Ihr Platz konnte nicht gespeichert werden. Sie können die Nachricht ab dem nächsten Schritt erneut öffnen.';

  @override
  String get couldNotDisplayMessage =>
      'Die Nachricht konnte nicht angezeigt werden. Öffnen Sie es erneut, um es erneut zu versuchen.';

  @override
  String get qrUnavailable => 'QR nicht verfügbar. Sie können diese Nachricht weiterhin kopieren.';

  @override
  String get replyCode => 'Antwortcode';

  @override
  String get deliveryCode => 'Liefercode';

  @override
  String get verificationCode => 'Bestätigungscode';

  @override
  String get keepCupcakeOffline =>
      'Um Cupcake offline zu halten, fotografieren Sie diesen QR mit einem separaten Telefon.';

  @override
  String get shareLink => 'Link teilen';

  @override
  String get couldNotShareLink =>
      'Der Link konnte nicht geteilt werden. Versuchen Sie es mit Link kopieren.';

  @override
  String get copyMessage => 'Nachricht kopieren';

  @override
  String get copyLink => 'Link kopieren';

  @override
  String get copiedToClipboard => 'In die Zwischenablage kopiert';

  @override
  String get couldNotCopy => 'Konnte nicht kopiert werden. Versuchen Sie es erneut.';

  @override
  String get openInCupcake => 'Im Cupcake öffnen';

  @override
  String get couldNotOpenCupcake =>
      'Cupcake konnte nicht geöffnet werden. Überprüfen Sie, ob es installiert ist.';

  @override
  String get shareQrImage => 'QR-Bild teilen';

  @override
  String get couldNotShareQrImage => 'Das QR-Bild konnte nicht geteilt werden.';

  @override
  String get checkRecoveryRequestError =>
      'Überprüfen Sie, ob es sich um eine Wiederherstellungsanfrage des ursprünglichen Eigentümers handelt, und versuchen Sie es erneut.';

  @override
  String get couldNotCompleteAction =>
      'Diese Aktion konnte nicht abgeschlossen werden. Überprüfen Sie den Passcode Ihres Geräts und versuchen Sie es erneut.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Vergleichen Sie diesen Code persönlich oder bei einem separaten vertrauenswürdigen Anruf mit $name. Geben Sie einen Wächter nur an seinen ursprünglichen Besitzer zurück: Jeder, der genügend Wächter gesammelt hat, kann die Brieftasche nehmen.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Verschlüsselter Guardian zur Wiederherstellung';

  @override
  String deleteGuardianTitle(String name) {
    return 'Den Wächter für $name löschen?';
  }

  @override
  String get deleteGuardianWarning =>
      'Der Besitzer benötigt diese Kopie möglicherweise, um sein Wallet wiederherzustellen. Erkundigen Sie sich bei ihnen, bevor Sie es löschen.';

  @override
  String get keepGuardian => 'Behalte den Wächter';

  @override
  String get deleteFromDevice => 'Von diesem Gerät löschen';

  @override
  String get custodyReceipt => 'Depotbestätigung';

  @override
  String importedOn(String date) {
    return 'Importiert · $date';
  }

  @override
  String get getRecoveryRequestTitle =>
      'Erhalten Sie eine Wiederherstellungsanfrage vom Eigentümer';

  @override
  String get getRecoveryRequestInstructions =>
      'Bitten Sie den ursprünglichen Besitzer, „Wächter anfordern“ aus „Cupcake in Cake Wallet“ auszuwählen. Wenn sie ihre Wiederherstellungsanfrage senden, fügen Sie sie hier ein oder scannen Sie ihren QR. Sie vergleichen einen Code, bevor Sie eine verschlüsselte Kopie zurücksenden.';

  @override
  String get pasteRecoveryRequest => 'Wiederherstellungsanfrage einfügen';

  @override
  String get scanRecoveryRequest => 'Wiederherstellungsanfrage scannen';

  @override
  String get savedGuardianInstructions =>
      'Auf diesem Gerät gespeichert. Bewahren Sie diesen Guardian auf, bis der Besitzer ihn benötigt, um sein Portemonnaie wiederherzustellen.';

  @override
  String get returnToOwner => 'Zurück zum Eigentümer';

  @override
  String get showCustodyReceipt => 'Depotbestätigung vorzeigen';

  @override
  String get returnGuardian => 'Rückkehrwächter';

  @override
  String get guardianDetails => 'Angaben zum Wächter';

  @override
  String get offlineGuardians => 'Offline-Wächter';

  @override
  String get receiveFromCakeWallet => 'Erhalten Sie von Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Verwenden Sie die Einladung oder den verschlüsselten Guardian, den Ihnen der Eigentümer gesendet hat.';

  @override
  String get setUpGuardian => 'Richten Sie einen Wächter ein';

  @override
  String inProgressCount(int count) {
    return 'In Bearbeitung ($count)';
  }

  @override
  String get expiredSetup => 'Abgelaufenes Setup';

  @override
  String get continueGuardianSetup => 'Setzen Sie die Guardian-Einrichtung fort';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Antwort $code\nErstellt · $created\nLäuft ab · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Antwort $code\nErstellt · $created\nAbgelaufen · $expires';
  }

  @override
  String get savedGuardians => 'Gerettete Wächter';

  @override
  String get noSavedGuardians =>
      'Wächter, die Sie für andere Personen behalten, werden hier angezeigt.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importiert · $date\nSicherung $id';
  }

  @override
  String get dateNotRecorded => 'Datum nicht erfasst';

  @override
  String invitationExpiresDates(String created, String expires) {
    return 'Einladung erstellt · $created UTC\nEinladung läuft ab · $expires';
  }

  @override
  String invitationExpiredDates(String created, String expires) {
    return 'Einladung erstellt · $created UTC\nEinladung abgelaufen · $expires';
  }

  @override
  String get errorInvitationExpired =>
      'Diese Einladung ist abgelaufen. Bitten Sie den Besitzer um eine neue Einladung in Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Bereits importiert. Öffnen Sie diesen Guardian in Saved Guardians, um seine Quittung anzuzeigen.';

  @override
  String get errorWrongDevice =>
      'Keine passende Antwort auf diesem Gerät. Öffnen Sie die Lieferung im Cupcake, der die Antwort erstellt hat.';

  @override
  String get errorWrongInvitation =>
      'Diese Lieferung gehört zu einer anderen Einladung. Bitten Sie den Guardian um eine verschlüsselte Antwort für diese Antwort.';

  @override
  String get errorSameBackup =>
      'Cupcake besitzt bereits einen Wächter aus diesem Backup. Der bestehende Guardian ist sicher. Verwenden Sie für eine andere Aktie eine andere Depotbank.';

  @override
  String get errorAuthentication =>
      'Die Geräteüberprüfung wurde nicht abgeschlossen. Entsperren Sie das iPhone und versuchen Sie es erneut.';

  @override
  String get errorStorage =>
      'Cupcake konnte nicht auf seinen geschützten Speicher zugreifen. Entsperren Sie das iPhone und versuchen Sie es erneut.';

  @override
  String get errorInvalidMessage =>
      'Diese Nachricht konnte nicht verifiziert werden. Bitten Sie den Eigentümer, die ursprüngliche Nachricht noch einmal zu teilen.';

  @override
  String get errorDeviceOperation =>
      'Das Gerät konnte den Vorgang nicht abschließen. Entsperren Sie das iPhone und versuchen Sie es erneut.';

  @override
  String get errorCouldNotSave =>
      'Dieser Wächter konnte nicht gespeichert werden. Überprüfen Sie Ihren Passcode und versuchen Sie es erneut.';

  @override
  String get errorCheckLink =>
      'Überprüfen Sie den Link oder QR von Cake Wallet. Die Lieferung muss zu dieser Cupcake-Einladung passen.';

  @override
  String get errorExpectDelivery =>
      'Bitten Sie den Eigentümer um den verschlüsselten Guardian, der mit Ihrer Antwort erstellt wurde.';

  @override
  String get errorAlreadyImportedGuardian => 'Dieser Guardian wurde bereits importiert.';

  @override
  String get errorCopyOrShowQr =>
      'Konnte nicht kopiert werden. Versuchen Sie es erneut oder zeigen Sie dem Eigentümer den QR.';

  @override
  String get stepInvitation => 'Einladung zur Vormundschaft';

  @override
  String get stepReply => 'Auf Cake Wallet antworten';

  @override
  String get stepDelivery => 'Erhalten Sie den verschlüsselten Wächter';

  @override
  String get stepVerify => 'Bestätigen und speichern Sie den Guardian';

  @override
  String get stepSaved => 'Wächter gerettet';

  @override
  String get createReply => 'Antwort erstellen';

  @override
  String get continueAction => 'Weitermachen';

  @override
  String get saveGuardian => 'Rette den Wächter';

  @override
  String get guardianSetup => 'Wächter-Setup';

  @override
  String get savedOnThisDevice => 'Auf diesem Gerät gespeichert';

  @override
  String get setupComplete => 'Einrichtung abgeschlossen';

  @override
  String stepOfFour(int step) {
    return 'Schritt $step von 4';
  }

  @override
  String get existingGuardian => 'Vorhandener Wächter';

  @override
  String get sendReceiptInstructions =>
      'Senden Sie diese Quittung an den Eigentümer, damit Cake Wallet die Verwahrung bestätigen kann.';

  @override
  String get sendReplyInstructions =>
      'Senden Sie Ihre Antwort an den Eigentümer oder zeigen Sie ihm diesen QR. Vergleichen Sie den Code bei einem vertrauenswürdigen Anruf oder persönlich.';

  @override
  String get openInvitationInstructions =>
      'Öffnen Sie die Einladung des Wallet-Inhabers, fügen Sie sie ein oder scannen Sie sie.';

  @override
  String get createReplyInstructions =>
      'Erstellen Sie eine Antwort, damit der Besitzer einen Wächter für diesen Cupcake verschlüsseln kann.';

  @override
  String get waitForDeliveryInstructions =>
      'Warten Sie, bis der Eigentümer den verschlüsselten Guardian sendet. Öffnen Sie ihren Link, fügen Sie ihn hier ein oder scannen Sie ihren QR.';

  @override
  String get replyCodeCompareWithCake => 'Antwortcode · Vergleichen Sie mit Cake Wallet';

  @override
  String get pasteLink => 'Link einfügen';

  @override
  String get showReplyAgain => 'Antwort erneut anzeigen';

  @override
  String get matchDeliveryCodeInstructions =>
      'Vergleichen Sie den Liefercode auf der Cake Wallet des Besitzers persönlich oder bei einem separaten vertrauenswürdigen Anruf.';

  @override
  String validUntil(String date) {
    return 'Gültig bis · $date';
  }

  @override
  String get theCodesMatch => 'Die Codes stimmen überein';

  @override
  String get localNameLabel => 'Lokaler Name für den Besitzer oder die Wallet';

  @override
  String get viewSavedGuardian => 'Gespeicherten Guardian anzeigen';

  @override
  String get copiedCopyAgain => 'Kopiert · Erneut kopieren';

  @override
  String get close => 'Schließen';

  @override
  String get finishLater => 'Später beenden';

  @override
  String get nearbyShare => 'In der Nähe teilen';

  @override
  String get nearbyReceive => 'In der Nähe empfangen';

  @override
  String get nearbySearching => 'Anderes Telefon wird gesucht';

  @override
  String get nearbySearchingHintSend =>
      'Bitte deinen Kontakt, Cupcake zu öffnen und „In der Nähe empfangen“ zu wählen.';

  @override
  String get nearbySearchingHintReceive =>
      'Bitte den Eigentümer, in Cake Wallet „In der Nähe teilen“ zu wählen.';

  @override
  String get nearbyFound => 'Halte die Telefone aneinander';

  @override
  String get nearbyFoundHint => 'Tippe die Oberkanten beider Telefone leicht aneinander.';

  @override
  String get nearbyConnectManually => 'Ohne Berührung verbinden';

  @override
  String get nearbyLinking => 'Sichere Verbindung wird hergestellt…';

  @override
  String get nearbyVerifyTitle => 'Zeigen beide Telefone dieselben Symbole?';

  @override
  String get nearbyVerifyHint =>
      'Bestätige nur, wenn die Symbole auf beiden Bildschirmen identisch sind. Wenn sie abweichen, versucht möglicherweise jemand, den Guardian abzufangen.';

  @override
  String get nearbyCodesMatch => 'Sie stimmen überein';

  @override
  String get nearbyCodesDiffer => 'Sie stimmen nicht überein';

  @override
  String get nearbyWaitingForOther => 'Warten auf die Bestätigung des anderen Telefons…';

  @override
  String get nearbyWorkingSend => 'Verschlüsselter Guardian wird gesendet…';

  @override
  String get nearbyWorkingReceive => 'Guardian wird gespeichert…';

  @override
  String get nearbyDoneSend => 'In Cupcake gespeichert';

  @override
  String get nearbyDoneSendHint =>
      'Cupcake hat den Guardian gespeichert und die Bestätigung zurückgesendet.';

  @override
  String get nearbyDoneReceive => 'Guardian erfolgreich gespeichert';

  @override
  String get nearbyDoneReceiveHint =>
      'Bewahre ihn auf, bis der Eigentümer ihn zur Wiederherstellung seiner Wallet braucht.';

  @override
  String get nearbyNameTitle => 'Für wen ist dieser Guardian?';

  @override
  String get nearbyFailedTimeout => 'Die Telefone haben zu lange gebraucht. Versuche es erneut.';

  @override
  String get nearbyFailedCancelled => 'Das Teilen wurde abgebrochen.';

  @override
  String get nearbyFailedMismatch =>
      'Die Symbole stimmten nicht überein, daher wurde nichts geteilt.';

  @override
  String get nearbyFailedTampered => 'Die Verbindung war nicht sicher, daher wurde nichts geteilt.';

  @override
  String get nearbyFailedProtocol =>
      'Das andere Telefon hat etwas Unerwartetes gesendet. Aktualisiere beide Apps und versuche es erneut.';

  @override
  String get nearbyFailedWrongPurpose =>
      'Das andere Telefon ist nicht bereit, einen Guardian zu empfangen.';

  @override
  String get nearbyFailedOperation =>
      'Der Guardian konnte nicht geteilt werden. Prüfe die Geräteauthentifizierung und versuche es erneut.';

  @override
  String get nearbyFailedDisconnected =>
      'Das andere Telefon wurde getrennt. Lass beide Apps geöffnet und versuche es erneut.';

  @override
  String get nearbyFailedSameBackup =>
      'Dieses Cupcake verwahrt bereits einen Guardian dieser Wallet. Jeder Verwahrer hat nur einen; wähle einen anderen Verwahrer.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'Die Geräteprüfung auf dem anderen Telefon wurde nicht abgeschlossen. Versuche es erneut.';
}
