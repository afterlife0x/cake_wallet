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
  String get compareReplyCodeTitle => 'Antwortcode vergleichen';

  @override
  String get verifyWithContactTitle => 'Mit Ihrem Kontakt prüfen';

  @override
  String get cancel => 'Abbrechen';

  @override
  String get codesMatch => 'Codes stimmen überein';

  @override
  String get done => 'Fertig';

  @override
  String get requestAnotherGuardian => 'Weiteren Anteil anfordern';

  @override
  String get separateRequestPerGuardian => 'Verwenden Sie für jeden Anteil eine eigene Anfrage.';

  @override
  String get showPendingQrAgain => 'Ausstehenden QR-Code erneut anzeigen';

  @override
  String get recoveryRequest => 'Wiederherstellungsanfrage';

  @override
  String get couldNotSavePlace =>
      'Ihr Fortschritt konnte nicht gespeichert werden. Sie können die Nachricht im nächsten Schritt erneut öffnen.';

  @override
  String get couldNotDisplayMessage =>
      'Die Nachricht konnte nicht angezeigt werden. Öffnen Sie sie erneut.';

  @override
  String get qrUnavailable =>
      'QR-Code nicht verfügbar. Sie können die Nachricht trotzdem kopieren.';

  @override
  String get replyCode => 'Antwortcode';

  @override
  String get deliveryCode => 'Übergabecode';

  @override
  String get verificationCode => 'Prüfcode';

  @override
  String get keepCupcakeOffline =>
      'Damit Cupcake offline bleibt, fotografieren Sie diesen QR-Code mit einem anderen Telefon.';

  @override
  String get shareLink => 'Link teilen';

  @override
  String get couldNotShareLink =>
      'Der Link konnte nicht geteilt werden. Versuchen Sie „Link kopieren“.';

  @override
  String get copyMessage => 'Nachricht kopieren';

  @override
  String get copyLink => 'Link kopieren';

  @override
  String get copiedToClipboard => 'In die Zwischenablage kopiert';

  @override
  String get couldNotCopy => 'Kopieren fehlgeschlagen. Versuchen Sie es erneut.';

  @override
  String get openInCupcake => 'In Cupcake öffnen';

  @override
  String get couldNotOpenCupcake =>
      'Cupcake konnte nicht geöffnet werden. Prüfen Sie, ob die App installiert ist.';

  @override
  String get shareQrImage => 'QR-Bild teilen';

  @override
  String get couldNotShareQrImage => 'Das QR-Bild konnte nicht geteilt werden.';

  @override
  String get checkRecoveryRequestError =>
      'Prüfen Sie, ob es sich um eine Wiederherstellungsanfrage des ursprünglichen Eigentümers handelt, und versuchen Sie es erneut.';

  @override
  String get couldNotCompleteAction =>
      'Die Aktion konnte nicht abgeschlossen werden. Prüfen Sie den Code Ihres Geräts und versuchen Sie es erneut.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Vergleichen Sie diesen Code mit $name, persönlich oder in einem separaten vertrauenswürdigen Anruf. Geben Sie einen Anteil nur an den ursprünglichen Eigentümer zurück: Wer genügend Anteile sammelt, kann die Wallet übernehmen.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Verschlüsselter Anteil zur Wiederherstellung';

  @override
  String deleteGuardianTitle(String name) {
    return 'Anteil von $name löschen?';
  }

  @override
  String get deleteGuardianWarning =>
      'Der Eigentümer benötigt diese Kopie möglicherweise, um seine Wallet wiederherzustellen. Fragen Sie vor dem Löschen nach.';

  @override
  String get keepGuardian => 'Behalten';

  @override
  String get deleteFromDevice => 'Von diesem Gerät löschen';

  @override
  String get custodyReceipt => 'Empfangsbestätigung';

  @override
  String importedOn(String date) {
    return 'Importiert · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Wiederherstellungsanfrage vom Eigentümer einholen';

  @override
  String get getRecoveryRequestInstructions =>
      'Bitten Sie den ursprünglichen Eigentümer, in Cake Wallet „Anteil von Cupcake anfordern“ zu wählen. Fügen Sie seine Anfrage hier ein oder scannen Sie den QR-Code. Bevor Sie eine verschlüsselte Kopie zurückgeben, vergleichen Sie einen Code.';

  @override
  String get pasteRecoveryRequest => 'Wiederherstellungsanfrage einfügen';

  @override
  String get scanRecoveryRequest => 'Wiederherstellungsanfrage scannen';

  @override
  String get savedGuardianInstructions =>
      'Auf diesem Gerät gespeichert. Bewahren Sie diesen Anteil auf, bis der Eigentümer ihn zur Wiederherstellung seiner Wallet benötigt.';

  @override
  String get returnToOwner => 'An den Eigentümer zurückgeben';

  @override
  String get showCustodyReceipt => 'Empfangsbestätigung anzeigen';

  @override
  String get returnGuardian => 'Anteil zurückgeben';

  @override
  String get guardianDetails => 'Details zum Anteil';

  @override
  String get offlineGuardians => 'Offline-Guardians';

  @override
  String get receiveFromCakeWallet => 'Von Cake Wallet empfangen';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Verwenden Sie die Einladung oder den verschlüsselten Anteil, den Ihnen der Eigentümer gesendet hat.';

  @override
  String get setUpGuardian => 'Anteil verwahren';

  @override
  String inProgressCount(int count) {
    return 'In Bearbeitung ($count)';
  }

  @override
  String get expiredSetup => 'Abgelaufene Einrichtung';

  @override
  String get continueGuardianSetup => 'Einrichtung fortsetzen';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Antwort $code\nErstellt · $created\nLäuft ab · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Antwort $code\nErstellt · $created\nAbgelaufen · $expires';
  }

  @override
  String get savedGuardians => 'Gespeicherte Anteile';

  @override
  String get noSavedGuardians => 'Hier erscheinen die Anteile, die Sie für andere aufbewahren.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importiert · $date\nBackup $id';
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
      'Diese Einladung ist abgelaufen. Bitten Sie den Eigentümer um eine neue Einladung in Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Bereits importiert. Öffnen Sie den Anteil unter „Gespeicherte Anteile“, um die Empfangsbestätigung anzuzeigen.';

  @override
  String get errorWrongDevice =>
      'Auf diesem Gerät gibt es keine passende Antwort. Öffnen Sie die Übergabe in dem Cupcake, das die Antwort erstellt hat.';

  @override
  String get errorWrongInvitation =>
      'Diese Übergabe gehört zu einer anderen Einladung. Bitten Sie um den Anteil, der für diese Antwort verschlüsselt wurde.';

  @override
  String get errorSameBackup =>
      'Cupcake verwahrt bereits einen Anteil aus diesem Backup. Der vorhandene Anteil ist sicher. Wählen Sie für einen weiteren Anteil einen anderen Verwahrer.';

  @override
  String get errorAuthentication =>
      'Die Geräteprüfung wurde nicht abgeschlossen. Entsperren Sie das Telefon und versuchen Sie es erneut.';

  @override
  String get errorStorage =>
      'Cupcake konnte nicht auf seinen geschützten Speicher zugreifen. Entsperren Sie das Telefon und versuchen Sie es erneut.';

  @override
  String get errorInvalidMessage =>
      'Diese Nachricht konnte nicht geprüft werden. Bitten Sie den Eigentümer, die ursprüngliche Nachricht erneut zu teilen.';

  @override
  String get errorDeviceOperation =>
      'Das Gerät konnte den Vorgang nicht abschließen. Entsperren Sie das Telefon und versuchen Sie es erneut.';

  @override
  String get errorCouldNotSave =>
      'Dieser Anteil konnte nicht gespeichert werden. Prüfen Sie den Code Ihres Geräts und versuchen Sie es erneut.';

  @override
  String get errorCheckLink =>
      'Prüfen Sie den Link oder QR-Code aus Cake Wallet. Die Übergabe muss zu dieser Cupcake-Einladung passen.';

  @override
  String get errorExpectDelivery =>
      'Bitten Sie den Eigentümer um den verschlüsselten Anteil, der mit Ihrer Antwort erstellt wurde.';

  @override
  String get errorAlreadyImportedGuardian => 'Dieser Anteil wurde bereits importiert.';

  @override
  String get errorCopyOrShowQr =>
      'Kopieren fehlgeschlagen. Versuchen Sie es erneut oder zeigen Sie dem Eigentümer den QR-Code.';

  @override
  String get stepInvitation => 'Einladung zur Verwahrung';

  @override
  String get stepReply => 'Cake Wallet antworten';

  @override
  String get stepDelivery => 'Verschlüsselten Anteil empfangen';

  @override
  String get stepVerify => 'Anteil prüfen und speichern';

  @override
  String get stepSaved => 'Anteil gespeichert';

  @override
  String get createReply => 'Antwort erstellen';

  @override
  String get continueAction => 'Weiter';

  @override
  String get saveGuardian => 'Anteil speichern';

  @override
  String get guardianSetup => 'Verwahrung einrichten';

  @override
  String get savedOnThisDevice => 'Auf diesem Gerät gespeichert';

  @override
  String get setupComplete => 'Einrichtung abgeschlossen';

  @override
  String stepOfFour(int step) {
    return 'Schritt $step von 4';
  }

  @override
  String get existingGuardian => 'Vorhandener Anteil';

  @override
  String get sendReceiptInstructions =>
      'Senden Sie diese Empfangsbestätigung an den Eigentümer, damit Cake Wallet die Verwahrung bestätigen kann.';

  @override
  String get sendReplyInstructions =>
      'Senden Sie Ihre Antwort an den Eigentümer oder zeigen Sie ihm diesen QR-Code. Vergleichen Sie den Code in einem vertrauenswürdigen Anruf oder persönlich.';

  @override
  String get openInvitationInstructions =>
      'Öffnen Sie die Einladung des Wallet-Inhabers, fügen Sie sie ein oder scannen Sie sie.';

  @override
  String get createReplyInstructions =>
      'Erstellen Sie eine Antwort, damit der Eigentümer einen Anteil für dieses Cupcake verschlüsseln kann.';

  @override
  String get waitForDeliveryInstructions =>
      'Warten Sie, bis der Eigentümer den verschlüsselten Anteil sendet. Öffnen Sie den Link, fügen Sie ihn hier ein oder scannen Sie den QR-Code.';

  @override
  String get replyCodeCompareWithCake => 'Antwortcode · mit Cake Wallet vergleichen';

  @override
  String get pasteLink => 'Link einfügen';

  @override
  String get showReplyAgain => 'Antwort erneut anzeigen';

  @override
  String get matchDeliveryCodeInstructions =>
      'Vergleichen Sie den Übergabecode mit dem in Cake Wallet des Eigentümers, persönlich oder in einem separaten vertrauenswürdigen Anruf.';

  @override
  String validUntil(String date) {
    return 'Gültig bis · $date';
  }

  @override
  String get theCodesMatch => 'Die Codes stimmen überein';

  @override
  String get localNameLabel => 'Lokaler Name für Eigentümer oder Wallet';

  @override
  String get viewSavedGuardian => 'Gespeicherten Anteil anzeigen';

  @override
  String get copiedCopyAgain => 'Kopiert · Erneut kopieren';

  @override
  String get close => 'Schließen';

  @override
  String get finishLater => 'Später fortsetzen';

  @override
  String get nearbyShare => 'In der Nähe teilen';

  @override
  String get nearbyReceive => 'In der Nähe empfangen';

  @override
  String get nearbySearching => 'Anderes Telefon wird gesucht';

  @override
  String get nearbySearchingHintSend =>
      'Bitten Sie Ihren Kontakt, Cupcake zu öffnen und „Receive nearby“ zu wählen.';

  @override
  String get nearbySearchingHintReceive =>
      'Bitten Sie den Eigentümer, in Cake Wallet „In der Nähe teilen“ zu wählen.';

  @override
  String get nearbyFound => 'Halten Sie die Telefone aneinander';

  @override
  String get nearbyFoundHint => 'Tippen Sie die Oberkanten beider Telefone leicht aneinander.';

  @override
  String get nearbyConnectManually => 'Ohne Berührung verbinden';

  @override
  String get nearbyLinking => 'Sichere Verbindung wird hergestellt…';

  @override
  String get nearbyVerifyTitle => 'Zeigen beide Telefone dieselben Symbole?';

  @override
  String get nearbyVerifyHint =>
      'Bestätigen Sie nur, wenn die Symbole auf beiden Bildschirmen identisch sind. Wenn sie abweichen, versucht möglicherweise jemand, den Anteil abzufangen.';

  @override
  String get nearbyCodesMatch => 'Sie stimmen überein';

  @override
  String get nearbyCodesDiffer => 'Sie stimmen nicht überein';

  @override
  String get nearbyWaitingForOther => 'Warten auf die Bestätigung des anderen Telefons…';

  @override
  String get nearbyWorkingSend => 'Verschlüsselter Anteil wird gesendet…';

  @override
  String get nearbyWorkingReceive => 'Anteil wird gespeichert…';

  @override
  String get nearbyDoneSend => 'In Cupcake gespeichert';

  @override
  String get nearbyDoneSendHint =>
      'Cupcake hat den Anteil gespeichert und die Empfangsbestätigung zurückgesendet.';

  @override
  String get nearbyDoneReceive => 'Anteil gespeichert';

  @override
  String get nearbyDoneReceiveHint =>
      'Bewahren Sie ihn auf, bis der Eigentümer ihn zur Wiederherstellung seiner Wallet braucht.';

  @override
  String get nearbyNameTitle => 'Wem gehört dieser Anteil?';

  @override
  String get nearbyFailedTimeout =>
      'Die Telefone haben zu lange gebraucht. Versuchen Sie es erneut.';

  @override
  String get nearbyFailedCancelled => 'Das Teilen wurde abgebrochen.';

  @override
  String get nearbyFailedMismatch =>
      'Die Symbole stimmten nicht überein, daher wurde nichts geteilt.';

  @override
  String get nearbyFailedTampered => 'Die Verbindung war nicht sicher, daher wurde nichts geteilt.';

  @override
  String get nearbyFailedProtocol =>
      'Das andere Telefon hat etwas Unerwartetes gesendet. Aktualisieren Sie beide Apps und versuchen Sie es erneut.';

  @override
  String get nearbyFailedWrongPurpose =>
      'Das andere Telefon ist nicht bereit, einen Anteil zu empfangen.';

  @override
  String get nearbyFailedOperation =>
      'Der Anteil konnte nicht geteilt werden. Prüfen Sie die Geräteauthentifizierung und versuchen Sie es erneut.';

  @override
  String get nearbyFailedDisconnected =>
      'Das andere Telefon wurde getrennt. Lassen Sie beide Apps geöffnet und versuchen Sie es erneut.';

  @override
  String get nearbyFailedSameBackup =>
      'Dieses Cupcake verwahrt bereits einen Anteil dieser Wallet. Jeder Verwahrer hat nur einen; wählen Sie einen anderen Verwahrer.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'Die Geräteprüfung auf dem anderen Telefon wurde nicht abgeschlossen. Versuchen Sie es erneut.';
}
