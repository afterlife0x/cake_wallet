// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'guardian_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class GuardianLocalizationsFr extends GuardianLocalizations {
  GuardianLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get scanQrCode => 'Scanner le code QR';

  @override
  String get openQrImage => 'Ouvrir l\'image QR';

  @override
  String get pasteFromClipboard => 'Coller depuis le presse-papiers';

  @override
  String get compareReplyCodeTitle => 'Comparez le code de réponse';

  @override
  String get verifyWithContactTitle => 'Vérifiez avec votre contact';

  @override
  String get cancel => 'Annuler';

  @override
  String get codesMatch => 'Les codes correspondent';

  @override
  String get done => 'Terminé';

  @override
  String get requestAnotherGuardian => 'Demander une autre part';

  @override
  String get separateRequestPerGuardian => 'Utilisez une demande distincte pour chaque part.';

  @override
  String get showPendingQrAgain => 'Afficher à nouveau le QR en attente';

  @override
  String get recoveryRequest => 'Demande de récupération';

  @override
  String get couldNotSavePlace =>
      'Impossible d’enregistrer votre progression. Vous pouvez rouvrir le message à l’étape suivante.';

  @override
  String get couldNotDisplayMessage =>
      'Impossible d\'afficher le message. Rouvrez-le pour réessayer.';

  @override
  String get qrUnavailable => 'QR indisponible. Vous pouvez tout de même copier ce message.';

  @override
  String get replyCode => 'Code de réponse';

  @override
  String get deliveryCode => 'Code de remise';

  @override
  String get verificationCode => 'Code de vérification';

  @override
  String get keepCupcakeOffline =>
      'Pour que Cupcake reste hors ligne, photographiez ce QR avec un autre téléphone.';

  @override
  String get shareLink => 'Partager le lien';

  @override
  String get couldNotShareLink => 'Impossible de partager le lien. Essayez « Copier le lien ».';

  @override
  String get copyMessage => 'Copier le message';

  @override
  String get copyLink => 'Copier le lien';

  @override
  String get copiedToClipboard => 'Copié dans le presse-papiers';

  @override
  String get couldNotCopy => 'Impossible de copier. Réessayez.';

  @override
  String get openInCupcake => 'Ouvrir dans Cupcake';

  @override
  String get couldNotOpenCupcake =>
      'Impossible d’ouvrir Cupcake. Vérifiez que l’application est installée.';

  @override
  String get shareQrImage => 'Partager l\'image QR';

  @override
  String get couldNotShareQrImage => 'Impossible de partager l\'image QR.';

  @override
  String get checkRecoveryRequestError =>
      'Vérifiez qu’il s’agit d’une demande de récupération du propriétaire d’origine et réessayez.';

  @override
  String get couldNotCompleteAction =>
      'Impossible d’effectuer cette action. Vérifiez le code de votre appareil et réessayez.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Comparez ce code avec $name en personne ou lors d’un autre appel de confiance. Ne rendez une part qu’à son propriétaire d’origine : quiconque réunit assez de parts peut s’emparer du portefeuille.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Part chiffrée pour la récupération';

  @override
  String deleteGuardianTitle(String name) {
    return 'Supprimer la part de $name ?';
  }

  @override
  String get deleteGuardianWarning =>
      'Le propriétaire peut avoir besoin de cette copie pour récupérer son portefeuille. Demandez-lui avant de la supprimer.';

  @override
  String get keepGuardian => 'Conserver';

  @override
  String get deleteFromDevice => 'Supprimer de cet appareil';

  @override
  String get custodyReceipt => 'Reçu de garde';

  @override
  String importedOn(String date) {
    return 'Importé · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Obtenez une demande de récupération du propriétaire';

  @override
  String get getRecoveryRequestInstructions =>
      'Demandez au propriétaire d’origine de choisir « Demander une part à Cupcake » dans Cake Wallet. Collez ici la demande qu’il vous envoie ou scannez son QR. Vous comparerez un code avant de rendre une copie chiffrée.';

  @override
  String get pasteRecoveryRequest => 'Coller la demande de récupération';

  @override
  String get scanRecoveryRequest => 'Scanner la demande de récupération';

  @override
  String get savedGuardianInstructions =>
      'Enregistrée sur cet appareil. Conservez cette part jusqu’à ce que le propriétaire en ait besoin pour récupérer son portefeuille.';

  @override
  String get returnToOwner => 'Rendre au propriétaire';

  @override
  String get showCustodyReceipt => 'Afficher le reçu de garde';

  @override
  String get returnGuardian => 'Rendre la part';

  @override
  String get guardianDetails => 'Détails de la part';

  @override
  String get offlineGuardians => 'Gardiens hors ligne';

  @override
  String get receiveFromCakeWallet => 'Recevoir de Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Utilisez l’invitation ou la part chiffrée que le propriétaire vous a envoyée.';

  @override
  String get setUpGuardian => 'Garder une part';

  @override
  String inProgressCount(int count) {
    return 'En cours ($count)';
  }

  @override
  String get expiredSetup => 'Configuration expirée';

  @override
  String get continueGuardianSetup => 'Continuer la configuration';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Réponse $code\nCréée · $created\nExpire · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Réponse $code\nCréée · $created\nExpirée · $expires';
  }

  @override
  String get savedGuardians => 'Parts enregistrées';

  @override
  String get noSavedGuardians =>
      'Les parts que vous gardez pour d’autres personnes apparaîtront ici.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importée · $date\nSauvegarde $id';
  }

  @override
  String get dateNotRecorded => 'Date non enregistrée';

  @override
  String invitationExpiresDates(String created, String expires) {
    return 'Invitation créée · $created UTC\nL\'invitation expire · $expires';
  }

  @override
  String invitationExpiredDates(String created, String expires) {
    return 'Invitation créée · $created UTC\nInvitation expirée · $expires';
  }

  @override
  String get errorInvitationExpired =>
      'Cette invitation a expiré. Demandez au propriétaire une nouvelle invitation dans Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Déjà importée. Ouvrez cette part dans « Parts enregistrées » pour afficher son reçu.';

  @override
  String get errorWrongDevice =>
      'Aucune réponse correspondante sur cet appareil. Ouvrez la remise dans le Cupcake qui a créé la réponse.';

  @override
  String get errorWrongInvitation =>
      'Cette remise correspond à une autre invitation. Demandez la part chiffrée pour cette réponse.';

  @override
  String get errorSameBackup =>
      'Cupcake détient déjà une part de cette sauvegarde. La part existante est en sécurité. Choisissez un autre dépositaire pour une autre part.';

  @override
  String get errorAuthentication =>
      'La vérification de l’appareil n’a pas abouti. Déverrouillez le téléphone et réessayez.';

  @override
  String get errorStorage =>
      'Cupcake n’a pas pu accéder à son stockage protégé. Déverrouillez le téléphone et réessayez.';

  @override
  String get errorInvalidMessage =>
      'Ce message n\'a pas pu être vérifié. Demandez au propriétaire de partager à nouveau le message d\'origine.';

  @override
  String get errorDeviceOperation =>
      'L’appareil n’a pas pu terminer l’opération. Déverrouillez le téléphone et réessayez.';

  @override
  String get errorCouldNotSave =>
      'Impossible d’enregistrer cette part. Vérifiez le code de votre appareil et réessayez.';

  @override
  String get errorCheckLink =>
      'Vérifiez le lien ou le QR de Cake Wallet. La remise doit correspondre à cette invitation Cupcake.';

  @override
  String get errorExpectDelivery =>
      'Demandez au propriétaire la part chiffrée créée avec votre réponse.';

  @override
  String get errorAlreadyImportedGuardian => 'Cette part a déjà été importée.';

  @override
  String get errorCopyOrShowQr =>
      'Impossible de copier. Réessayez ou montrez le QR au propriétaire.';

  @override
  String get stepInvitation => 'Invitation à la garde';

  @override
  String get stepReply => 'Répondre à Cake Wallet';

  @override
  String get stepDelivery => 'Recevez la part chiffrée';

  @override
  String get stepVerify => 'Vérifiez et enregistrez la part';

  @override
  String get stepSaved => 'Part enregistrée';

  @override
  String get createReply => 'Créer une réponse';

  @override
  String get continueAction => 'Continuer';

  @override
  String get saveGuardian => 'Enregistrer la part';

  @override
  String get guardianSetup => 'Configuration de la garde';

  @override
  String get savedOnThisDevice => 'Enregistrée sur cet appareil';

  @override
  String get setupComplete => 'Configuration terminée';

  @override
  String stepOfFour(int step) {
    return 'Étape $step sur 4';
  }

  @override
  String get existingGuardian => 'Part existante';

  @override
  String get sendReceiptInstructions =>
      'Envoyez ce reçu au propriétaire afin que Cake Wallet puisse confirmer la garde.';

  @override
  String get sendReplyInstructions =>
      'Envoyez votre réponse au propriétaire ou montrez-lui ce QR. Comparez le code lors d\'un appel de confiance ou en personne.';

  @override
  String get openInvitationInstructions =>
      'Ouvrez, collez ou scannez l’invitation du propriétaire du portefeuille.';

  @override
  String get createReplyInstructions =>
      'Créez une réponse afin que le propriétaire puisse chiffrer une part pour ce Cupcake.';

  @override
  String get waitForDeliveryInstructions =>
      'Attendez que le propriétaire envoie la part chiffrée. Ouvrez son lien, collez-le ici ou scannez son QR.';

  @override
  String get replyCodeCompareWithCake => 'Code de réponse · à comparer avec Cake Wallet';

  @override
  String get pasteLink => 'Coller le lien';

  @override
  String get showReplyAgain => 'Afficher à nouveau la réponse';

  @override
  String get matchDeliveryCodeInstructions =>
      'Comparez le code de remise avec celui affiché dans le Cake Wallet du propriétaire, en personne ou lors d’un autre appel de confiance.';

  @override
  String validUntil(String date) {
    return 'Valable jusqu\'au · $date';
  }

  @override
  String get theCodesMatch => 'Les codes correspondent';

  @override
  String get localNameLabel => 'Nom local du propriétaire ou du portefeuille';

  @override
  String get viewSavedGuardian => 'Afficher la part enregistrée';

  @override
  String get copiedCopyAgain => 'Copié · Copier à nouveau';

  @override
  String get close => 'Fermer';

  @override
  String get finishLater => 'Terminer plus tard';

  @override
  String get nearbyShare => 'Partager à proximité';

  @override
  String get nearbyReceive => 'Recevoir à proximité';

  @override
  String get nearbySearching => 'Recherche de l’autre téléphone';

  @override
  String get nearbySearchingHintSend =>
      'Demandez à votre contact d’ouvrir Cupcake et de choisir « Receive nearby ».';

  @override
  String get nearbySearchingHintReceive =>
      'Demandez au propriétaire de choisir « Partager à proximité » dans Cake Wallet.';

  @override
  String get nearbyFound => 'Rapprochez les téléphones';

  @override
  String get nearbyFoundHint =>
      'Tapotez doucement le haut des deux téléphones l’un contre l’autre.';

  @override
  String get nearbyConnectManually => 'Connecter sans contact';

  @override
  String get nearbyLinking => 'Connexion sécurisée…';

  @override
  String get nearbyVerifyTitle => 'Les deux téléphones affichent-ils les mêmes symboles ?';

  @override
  String get nearbyVerifyHint =>
      'Ne confirmez que si les symboles sont identiques sur les deux écrans. S’ils diffèrent, quelqu’un essaie peut-être d’intercepter la part.';

  @override
  String get nearbyCodesMatch => 'Ils correspondent';

  @override
  String get nearbyCodesDiffer => 'Ils ne correspondent pas';

  @override
  String get nearbyWaitingForOther => 'En attente de la confirmation de l’autre téléphone…';

  @override
  String get nearbyWorkingSend => 'Envoi de la part chiffrée…';

  @override
  String get nearbyWorkingReceive => 'Enregistrement de la part…';

  @override
  String get nearbyDoneSend => 'Enregistrée dans Cupcake';

  @override
  String get nearbyDoneSendHint => 'Cupcake a enregistré la part et renvoyé son reçu.';

  @override
  String get nearbyDoneReceive => 'Part enregistrée';

  @override
  String get nearbyDoneReceiveHint =>
      'Conservez-la jusqu’à ce que le propriétaire en ait besoin pour récupérer son portefeuille.';

  @override
  String get nearbyNameTitle => 'À qui appartient cette part ?';

  @override
  String get nearbyFailedTimeout => 'Les téléphones ont mis trop de temps. Réessayez.';

  @override
  String get nearbyFailedCancelled => 'Le partage a été annulé.';

  @override
  String get nearbyFailedMismatch => 'Les symboles ne correspondaient pas, rien n’a été partagé.';

  @override
  String get nearbyFailedTampered => 'La connexion n’était pas sécurisée, rien n’a été partagé.';

  @override
  String get nearbyFailedProtocol =>
      'L’autre téléphone a envoyé une donnée inattendue. Mettez à jour les deux apps et réessayez.';

  @override
  String get nearbyFailedWrongPurpose => 'L’autre téléphone n’est pas prêt à recevoir une part.';

  @override
  String get nearbyFailedOperation =>
      'La part n’a pas pu être partagée. Vérifiez l’authentification de l’appareil et réessayez.';

  @override
  String get nearbyFailedDisconnected =>
      'L’autre téléphone s’est déconnecté. Gardez les deux apps ouvertes et réessayez.';

  @override
  String get nearbyFailedSameBackup =>
      'Ce Cupcake détient déjà une part de ce portefeuille. Chaque dépositaire n’en garde qu’une ; choisissez un autre dépositaire.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'La vérification de l’appareil sur l’autre téléphone n’a pas abouti. Réessayez.';
}
