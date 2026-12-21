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
  String get verifyWithContactTitle => 'Vérifiez auprès de votre contact';

  @override
  String get cancel => 'Annuler';

  @override
  String get codesMatch => 'Les codes correspondent';

  @override
  String get done => 'Fait';

  @override
  String get requestAnotherGuardian => 'Demander un autre tuteur';

  @override
  String get separateRequestPerGuardian => 'Utilisez une demande distincte pour chaque tuteur.';

  @override
  String get showPendingQrAgain => 'Afficher à nouveau le QR en attente';

  @override
  String get recoveryRequest => 'Demande de récupération';

  @override
  String get couldNotSavePlace =>
      'Impossible d\'enregistrer votre place. Vous pouvez rouvrir le message à partir de l\'étape suivante.';

  @override
  String get couldNotDisplayMessage =>
      'Impossible d\'afficher le message. Rouvrez-le pour réessayer.';

  @override
  String get qrUnavailable => 'QR indisponible. Vous pouvez toujours copier ce message.';

  @override
  String get replyCode => 'Code de réponse';

  @override
  String get deliveryCode => 'Code de livraison';

  @override
  String get verificationCode => 'Le code de vérification';

  @override
  String get keepCupcakeOffline =>
      'Pour garder Cupcake hors ligne, photographiez ce QR avec un téléphone séparé.';

  @override
  String get shareLink => 'Partager le lien';

  @override
  String get couldNotShareLink => 'Impossible de partager le lien. Essayez de copier le lien.';

  @override
  String get copyMessage => 'Copier le message';

  @override
  String get copyLink => 'Copier le lien';

  @override
  String get copiedToClipboard => 'Copié dans le presse-papiers';

  @override
  String get couldNotCopy => 'Impossible de copier. Essayer à nouveau.';

  @override
  String get openInCupcake => 'Ouvrir dans Cupcake';

  @override
  String get couldNotOpenCupcake => 'Impossible d\'ouvrir Cupcake. Vérifiez qu\'il est installé.';

  @override
  String get shareQrImage => 'Partager l\'image QR';

  @override
  String get couldNotShareQrImage => 'Impossible de partager l\'image QR.';

  @override
  String get checkRecoveryRequestError =>
      'Vérifiez qu\'il s\'agit d\'une demande de récupération émanant du propriétaire d\'origine et réessayez.';

  @override
  String get couldNotCompleteAction =>
      'Impossible de terminer cette action. Vérifiez le code d\'accès de votre appareil et réessayez.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Comparez ce code avec $name en personne ou lors d\'un appel de confiance distinct. Renvoyez un Gardien uniquement à son propriétaire d\'origine : quiconque collecte suffisamment de Gardiens peut prendre le portefeuille.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Guardian crypté pour la récupération';

  @override
  String deleteGuardianTitle(String name) {
    return 'Supprimer le Gardien de $name ?';
  }

  @override
  String get deleteGuardianWarning =>
      'Le propriétaire peut avoir besoin de cette copie pour récupérer son portefeuille. Vérifiez auprès d\'eux avant de le supprimer.';

  @override
  String get keepGuardian => 'Garder le gardien';

  @override
  String get deleteFromDevice => 'Supprimer de cet appareil';

  @override
  String get custodyReceipt => 'Récépissé de garde';

  @override
  String importedOn(String date) {
    return 'Importé · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Obtenez une demande de récupération du propriétaire';

  @override
  String get getRecoveryRequestInstructions =>
      'Demandez au propriétaire d\'origine de choisir Request Guardian de Cupcake dans Cake Wallet. Lorsqu\'ils envoient leur demande de récupération, collez-la ici ou scannez leur QR. Vous comparerez un code avant de renvoyer une copie cryptée.';

  @override
  String get pasteRecoveryRequest => 'Coller la demande de récupération';

  @override
  String get scanRecoveryRequest => 'Demande de récupération par analyse';

  @override
  String get savedGuardianInstructions =>
      'Enregistré sur cet appareil. Keep this Guardian until the owner needs it to recover their wallet.';

  @override
  String get returnToOwner => 'Retour au propriétaire';

  @override
  String get showCustodyReceipt => 'Montrer le récépissé de garde';

  @override
  String get returnGuardian => 'Gardien de retour';

  @override
  String get guardianDetails => 'Détails du tuteur';

  @override
  String get offlineGuardians => 'Gardiens hors ligne';

  @override
  String get receiveFromCakeWallet => 'Recevoir de Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Utilisez l\'invitation ou le Guardian crypté que le propriétaire vous a envoyé.';

  @override
  String get setUpGuardian => 'Configurer un tuteur';

  @override
  String inProgressCount(int count) {
    return 'En cours ($count)';
  }

  @override
  String get expiredSetup => 'Configuration expirée';

  @override
  String get continueGuardianSetup => 'Continuer la configuration du Guardian';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Répondre $code\nCréé · $created\nExpire · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Répondre $code\nCréé · $created\nExpiré · $expires';
  }

  @override
  String get savedGuardians => 'Gardiens sauvés';

  @override
  String get noSavedGuardians =>
      'Les tuteurs que vous gardez pour d’autres personnes apparaîtront ici.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importé · $date\nSauvegarde $id';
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
      'Déjà importé. Ouvrez ce Guardian dans Saved Guardians pour montrer son reçu.';

  @override
  String get errorWrongDevice =>
      'Aucune réponse correspondante sur cet appareil. Ouvrez la diffusion dans le Cupcake qui a créé la réponse.';

  @override
  String get errorWrongInvitation =>
      'Cette livraison appartient à une invitation différente. Demandez le Guardian crypté pour cette réponse.';

  @override
  String get errorSameBackup =>
      'Cupcake détient déjà un Gardien de cette sauvegarde. Le Guardian existant est en sécurité. Utilisez un autre dépositaire pour un autre partage.';

  @override
  String get errorAuthentication =>
      'La vérification de l\'appareil n\'est pas terminée. Déverrouillez l\'iPhone et réessayez.';

  @override
  String get errorStorage =>
      'Cupcake n\'a pas pu accéder à son espace de stockage protégé. Déverrouillez l\'iPhone et réessayez.';

  @override
  String get errorInvalidMessage =>
      'Ce message n\'a pas pu être vérifié. Demandez au propriétaire de partager à nouveau le message d\'origine.';

  @override
  String get errorDeviceOperation =>
      'L\'appareil n\'a pas pu terminer l\'opération. Déverrouillez l\'iPhone et réessayez.';

  @override
  String get errorCouldNotSave =>
      'Impossible de sauver ce Gardien. Vérifiez votre mot de passe et réessayez.';

  @override
  String get errorCheckLink =>
      'Vérifiez le lien ou le QR de Cake Wallet. La livraison doit correspondre à cette invitation Cupcake.';

  @override
  String get errorExpectDelivery =>
      'Demandez au propriétaire le Guardian crypté créé avec votre réponse.';

  @override
  String get errorAlreadyImportedGuardian => 'Ce Guardian a déjà été importé.';

  @override
  String get errorCopyOrShowQr =>
      'Impossible de copier. Réessayez ou montrez le QR au propriétaire.';

  @override
  String get stepInvitation => 'Invitation à la garde du tuteur';

  @override
  String get stepReply => 'Répondre à Cake Wallet';

  @override
  String get stepDelivery => 'Recevez le Guardian crypté';

  @override
  String get stepVerify => 'Vérifier et enregistrer Guardian';

  @override
  String get stepSaved => 'Gardien sauvé';

  @override
  String get createReply => 'Créer une réponse';

  @override
  String get continueAction => 'Continuer';

  @override
  String get saveGuardian => 'Sauver le gardien';

  @override
  String get guardianSetup => 'Configuration du gardien';

  @override
  String get savedOnThisDevice => 'Enregistré sur cet appareil';

  @override
  String get setupComplete => 'Configuration terminée';

  @override
  String stepOfFour(int step) {
    return 'Étape $step sur 4';
  }

  @override
  String get existingGuardian => 'Tuteur existant';

  @override
  String get sendReceiptInstructions =>
      'Envoyez ce reçu au propriétaire afin que Cake Wallet puisse confirmer la garde.';

  @override
  String get sendReplyInstructions =>
      'Envoyez votre réponse au propriétaire ou montrez-lui ce QR. Comparez le code lors d\'un appel de confiance ou en personne.';

  @override
  String get openInvitationInstructions =>
      'Ouvrez, collez ou numérisez l\'invitation du propriétaire du portefeuille.';

  @override
  String get createReplyInstructions =>
      'Créez une réponse afin que le propriétaire puisse chiffrer un Gardien pour ce Cupcake.';

  @override
  String get waitForDeliveryInstructions =>
      'Attendez que le propriétaire envoie le Guardian crypté. Ouvrez leur lien, collez-le ici ou scannez leur QR.';

  @override
  String get replyCodeCompareWithCake => 'Code de réponse · comparer avec Cake Wallet';

  @override
  String get pasteLink => 'Coller le lien';

  @override
  String get showReplyAgain => 'Afficher à nouveau la réponse';

  @override
  String get matchDeliveryCodeInstructions =>
      'Faites correspondre le code de livraison sur le Cake Wallet du propriétaire, en personne ou lors d\'un appel de confiance distinct.';

  @override
  String validUntil(String date) {
    return 'Valable jusqu\'au · $date';
  }

  @override
  String get theCodesMatch => 'Les codes correspondent';

  @override
  String get localNameLabel => 'Nom local du propriétaire ou du portefeuille';

  @override
  String get viewSavedGuardian => 'Afficher le gardien enregistré';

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
      'Demandez à votre contact d’ouvrir Cupcake et de choisir Recevoir à proximité.';

  @override
  String get nearbySearchingHintReceive =>
      'Demandez au propriétaire de choisir Partager à proximité dans Cake Wallet.';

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
      'Ne confirmez que si les symboles sont identiques sur les deux écrans. S’ils diffèrent, quelqu’un essaie peut-être d’intercepter le Guardian.';

  @override
  String get nearbyCodesMatch => 'Ils correspondent';

  @override
  String get nearbyCodesDiffer => 'Ils ne correspondent pas';

  @override
  String get nearbyWaitingForOther => 'En attente de la confirmation de l’autre téléphone…';

  @override
  String get nearbyWorkingSend => 'Envoi du Guardian chiffré…';

  @override
  String get nearbyWorkingReceive => 'Enregistrement du Guardian…';

  @override
  String get nearbyDoneSend => 'Enregistré dans Cupcake';

  @override
  String get nearbyDoneSendHint => 'Cupcake a enregistré le Guardian et renvoyé son reçu.';

  @override
  String get nearbyDoneReceive => 'Guardian enregistré avec succès';

  @override
  String get nearbyDoneReceiveHint =>
      'Conservez-le jusqu’à ce que le propriétaire en ait besoin pour récupérer son portefeuille.';

  @override
  String get nearbyNameTitle => 'À qui appartient ce Guardian ?';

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
  String get nearbyFailedWrongPurpose => 'L’autre téléphone n’est pas prêt à recevoir un Guardian.';

  @override
  String get nearbyFailedOperation =>
      'Le Guardian n’a pas pu être partagé. Vérifiez l’authentification de l’appareil et réessayez.';

  @override
  String get nearbyFailedDisconnected =>
      'L’autre téléphone s’est déconnecté. Gardez les deux apps ouvertes et réessayez.';

  @override
  String get nearbyFailedSameBackup =>
      'Ce Cupcake détient déjà un Guardian de ce portefeuille. Chaque gardien n’en garde qu’un ; choisissez un autre gardien.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'La vérification de l’appareil sur l’autre téléphone n’a pas abouti. Réessayez.';
}
