// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'guardian_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class GuardianLocalizationsEs extends GuardianLocalizations {
  GuardianLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get scanQrCode => 'Escanear código QR';

  @override
  String get openQrImage => 'Abrir imagen QR';

  @override
  String get pasteFromClipboard => 'Pegar desde el portapapeles';

  @override
  String get compareReplyCodeTitle => 'Compara el código de respuesta';

  @override
  String get verifyWithContactTitle => 'Verifícalo con tu contacto';

  @override
  String get cancel => 'Cancelar';

  @override
  String get codesMatch => 'Los códigos coinciden';

  @override
  String get done => 'Listo';

  @override
  String get requestAnotherGuardian => 'Pedir otro fragmento';

  @override
  String get separateRequestPerGuardian => 'Usa una solicitud distinta para cada fragmento.';

  @override
  String get showPendingQrAgain => 'Volver a mostrar el QR pendiente';

  @override
  String get recoveryRequest => 'Solicitud de recuperación';

  @override
  String get couldNotSavePlace =>
      'No se ha podido guardar en qué paso estabas. Puedes volver a abrir el mensaje desde el paso siguiente.';

  @override
  String get couldNotDisplayMessage =>
      'No se ha podido mostrar el mensaje. Vuelve a abrirlo para intentarlo de nuevo.';

  @override
  String get qrUnavailable => 'QR no disponible. Aun así, puedes copiar el mensaje.';

  @override
  String get replyCode => 'Código de respuesta';

  @override
  String get deliveryCode => 'Código de entrega';

  @override
  String get verificationCode => 'Código de verificación';

  @override
  String get keepCupcakeOffline =>
      'Para que Cupcake siga sin conexión, fotografía este QR con otro teléfono.';

  @override
  String get shareLink => 'Compartir enlace';

  @override
  String get couldNotShareLink =>
      'No se ha podido compartir el enlace. Prueba con «Copiar enlace».';

  @override
  String get copyMessage => 'Copiar mensaje';

  @override
  String get copyLink => 'Copiar enlace';

  @override
  String get copiedToClipboard => 'Copiado al portapapeles';

  @override
  String get couldNotCopy => 'No se ha podido copiar. Inténtalo de nuevo.';

  @override
  String get openInCupcake => 'Abrir en Cupcake';

  @override
  String get couldNotOpenCupcake => 'No se ha podido abrir Cupcake. Comprueba que esté instalada.';

  @override
  String get shareQrImage => 'Compartir imagen QR';

  @override
  String get couldNotShareQrImage => 'No se ha podido compartir la imagen QR.';

  @override
  String get checkRecoveryRequestError =>
      'Comprueba que es una solicitud de recuperación del propietario original y vuelve a intentarlo.';

  @override
  String get couldNotCompleteAction =>
      'No se ha podido completar la acción. Comprueba el código de tu dispositivo y vuelve a intentarlo.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Compara este código con $name en persona o en otra llamada de confianza. Devuelve el fragmento solo a su propietario original: quien reúna suficientes fragmentos puede quedarse con la billetera.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Fragmento cifrado para la recuperación';

  @override
  String deleteGuardianTitle(String name) {
    return '¿Eliminar el fragmento de $name?';
  }

  @override
  String get deleteGuardianWarning =>
      'El propietario puede necesitar esta copia para recuperar su billetera. Consúltalo con esa persona antes de eliminarla.';

  @override
  String get keepGuardian => 'Conservar';

  @override
  String get deleteFromDevice => 'Eliminar de este dispositivo';

  @override
  String get custodyReceipt => 'Recibo de custodia';

  @override
  String importedOn(String date) {
    return 'Importado · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Consigue una solicitud de recuperación del propietario';

  @override
  String get getRecoveryRequestInstructions =>
      'Pide al propietario original que elija «Pedir fragmento a Cupcake» en Cake Wallet. Pega aquí la solicitud que te envíe o escanea su QR. Compararás un código antes de devolver una copia cifrada.';

  @override
  String get pasteRecoveryRequest => 'Pegar solicitud de recuperación';

  @override
  String get scanRecoveryRequest => 'Escanear solicitud de recuperación';

  @override
  String get savedGuardianInstructions =>
      'Guardado en este dispositivo. Consérvalo hasta que el propietario lo necesite para recuperar su billetera.';

  @override
  String get returnToOwner => 'Devolver al propietario';

  @override
  String get showCustodyReceipt => 'Mostrar recibo de custodia';

  @override
  String get returnGuardian => 'Devolver fragmento';

  @override
  String get guardianDetails => 'Detalles del fragmento';

  @override
  String get offlineGuardians => 'Guardianes sin conexión';

  @override
  String get receiveFromCakeWallet => 'Recibir de Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Usa la invitación o el fragmento cifrado que te ha enviado el propietario.';

  @override
  String get setUpGuardian => 'Custodiar un fragmento';

  @override
  String inProgressCount(int count) {
    return 'En curso ($count)';
  }

  @override
  String get expiredSetup => 'Configuración caducada';

  @override
  String get continueGuardianSetup => 'Continuar la configuración';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Respuesta $code\nCreada · $created\nCaduca · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Respuesta $code\nCreada · $created\nCaducada · $expires';
  }

  @override
  String get savedGuardians => 'Fragmentos guardados';

  @override
  String get noSavedGuardians => 'Aquí aparecerán los fragmentos que guardes para otras personas.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importado · $date\nCopia $id';
  }

  @override
  String get dateNotRecorded => 'Fecha no registrada';

  @override
  String invitationExpiresDates(String created, String expires) {
    return 'Invitación creada · $created UTC\nLa invitación caduca · $expires';
  }

  @override
  String invitationExpiredDates(String created, String expires) {
    return 'Invitación creada · $created UTC\nLa invitación caducó · $expires';
  }

  @override
  String get errorInvitationExpired =>
      'Esta invitación ha caducado. Pide otra al propietario en Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Ya está importado. Ábrelo en «Fragmentos guardados» para ver su recibo.';

  @override
  String get errorWrongDevice =>
      'En este dispositivo no hay una respuesta que corresponda. Abre la entrega en el Cupcake que creó la respuesta.';

  @override
  String get errorWrongInvitation =>
      'Esta entrega es de otra invitación. Pide el fragmento cifrado para esta respuesta.';

  @override
  String get errorSameBackup =>
      'Cupcake ya guarda un fragmento de esta copia de seguridad, y está a salvo. Usa otro custodio para otro fragmento.';

  @override
  String get errorAuthentication =>
      'La verificación del dispositivo no ha terminado. Desbloquea el teléfono y vuelve a intentarlo.';

  @override
  String get errorStorage =>
      'Cupcake no ha podido acceder a su almacenamiento protegido. Desbloquea el teléfono y vuelve a intentarlo.';

  @override
  String get errorInvalidMessage =>
      'No se ha podido verificar este mensaje. Pide al propietario que vuelva a compartir el original.';

  @override
  String get errorDeviceOperation =>
      'El dispositivo no ha podido completar la operación. Desbloquea el teléfono y vuelve a intentarlo.';

  @override
  String get errorCouldNotSave =>
      'No se ha podido guardar este fragmento. Comprueba el código de tu dispositivo y vuelve a intentarlo.';

  @override
  String get errorCheckLink =>
      'Revisa el enlace o el QR de Cake Wallet. La entrega debe corresponder a esta invitación de Cupcake.';

  @override
  String get errorExpectDelivery =>
      'Pide al propietario el fragmento cifrado que se creó con tu respuesta.';

  @override
  String get errorAlreadyImportedGuardian => 'Este fragmento ya se ha importado.';

  @override
  String get errorCopyOrShowQr =>
      'No se ha podido copiar. Inténtalo de nuevo o enseña el QR al propietario.';

  @override
  String get stepInvitation => 'Invitación de custodia';

  @override
  String get stepReply => 'Responder a Cake Wallet';

  @override
  String get stepDelivery => 'Recibe el fragmento cifrado';

  @override
  String get stepVerify => 'Verifica y guarda el fragmento';

  @override
  String get stepSaved => 'Fragmento guardado';

  @override
  String get createReply => 'Crear respuesta';

  @override
  String get continueAction => 'Continuar';

  @override
  String get saveGuardian => 'Guardar fragmento';

  @override
  String get guardianSetup => 'Configuración de la custodia';

  @override
  String get savedOnThisDevice => 'Guardado en este dispositivo';

  @override
  String get setupComplete => 'Configuración completa';

  @override
  String stepOfFour(int step) {
    return 'Paso $step de 4';
  }

  @override
  String get existingGuardian => 'Fragmento ya guardado';

  @override
  String get sendReceiptInstructions =>
      'Envía este recibo al propietario para que Cake Wallet pueda confirmar la custodia.';

  @override
  String get sendReplyInstructions =>
      'Envía tu respuesta al propietario o enséñale este QR. Compara el código con esa persona en una llamada de confianza o cara a cara.';

  @override
  String get openInvitationInstructions =>
      'Abre, pega o escanea la invitación del propietario de la billetera.';

  @override
  String get createReplyInstructions =>
      'Crea una respuesta para que el propietario pueda cifrar un fragmento para este Cupcake.';

  @override
  String get waitForDeliveryInstructions =>
      'Espera a que el propietario te envíe el fragmento cifrado. Abre su enlace, pégalo aquí o escanea su QR.';

  @override
  String get replyCodeCompareWithCake => 'Código de respuesta · compáralo con Cake Wallet';

  @override
  String get pasteLink => 'Pegar enlace';

  @override
  String get showReplyAgain => 'Volver a mostrar la respuesta';

  @override
  String get matchDeliveryCodeInstructions =>
      'Compara el código de entrega con el que aparece en el Cake Wallet del propietario, en persona o en otra llamada de confianza.';

  @override
  String validUntil(String date) {
    return 'Válido hasta · $date';
  }

  @override
  String get theCodesMatch => 'Los códigos coinciden';

  @override
  String get localNameLabel => 'Nombre local del propietario o la billetera';

  @override
  String get viewSavedGuardian => 'Ver fragmento guardado';

  @override
  String get copiedCopyAgain => 'Copiado · Copiar de nuevo';

  @override
  String get close => 'Cerrar';

  @override
  String get finishLater => 'Terminar más tarde';

  @override
  String get nearbyShare => 'Compartir cerca';

  @override
  String get nearbyReceive => 'Recibir cerca';

  @override
  String get nearbySearching => 'Buscando el otro teléfono';

  @override
  String get nearbySearchingHintSend =>
      'Pide a tu contacto que abra Cupcake y elija «Receive nearby».';

  @override
  String get nearbySearchingHintReceive =>
      'Pide al propietario que elija «Compartir cerca» en Cake Wallet.';

  @override
  String get nearbyFound => 'Junta los teléfonos';

  @override
  String get nearbyFoundHint => 'Junta con suavidad la parte superior de los dos teléfonos.';

  @override
  String get nearbyConnectManually => 'Conectar sin juntarlos';

  @override
  String get nearbyLinking => 'Conectando de forma segura…';

  @override
  String get nearbyVerifyTitle => '¿Muestran los dos teléfonos los mismos símbolos?';

  @override
  String get nearbyVerifyHint =>
      'Confirma solo si los símbolos son idénticos en ambas pantallas. Si no coinciden, alguien podría estar intentando interceptar el fragmento.';

  @override
  String get nearbyCodesMatch => 'Coinciden';

  @override
  String get nearbyCodesDiffer => 'No coinciden';

  @override
  String get nearbyWaitingForOther => 'Esperando a que el otro teléfono confirme…';

  @override
  String get nearbyWorkingSend => 'Enviando el fragmento cifrado…';

  @override
  String get nearbyWorkingReceive => 'Guardando el fragmento…';

  @override
  String get nearbyDoneSend => 'Guardado en Cupcake';

  @override
  String get nearbyDoneSendHint => 'Cupcake ha guardado el fragmento y ha devuelto su recibo.';

  @override
  String get nearbyDoneReceive => 'Fragmento guardado';

  @override
  String get nearbyDoneReceiveHint =>
      'Consérvalo hasta que el propietario lo necesite para recuperar su billetera.';

  @override
  String get nearbyNameTitle => '¿De quién es este fragmento?';

  @override
  String get nearbyFailedTimeout => 'Los teléfonos han tardado demasiado. Inténtalo de nuevo.';

  @override
  String get nearbyFailedCancelled => 'Se ha cancelado el envío.';

  @override
  String get nearbyFailedMismatch =>
      'Los símbolos no coincidían, así que no se ha compartido nada.';

  @override
  String get nearbyFailedTampered => 'La conexión no era segura, así que no se ha compartido nada.';

  @override
  String get nearbyFailedProtocol =>
      'El otro teléfono ha enviado algo inesperado. Actualiza ambas apps e inténtalo de nuevo.';

  @override
  String get nearbyFailedWrongPurpose =>
      'El otro teléfono no está preparado para recibir un fragmento.';

  @override
  String get nearbyFailedOperation =>
      'No se ha podido compartir el fragmento. Comprueba la autenticación del dispositivo e inténtalo de nuevo.';

  @override
  String get nearbyFailedDisconnected =>
      'El otro teléfono se ha desconectado. Mantén ambas apps abiertas e inténtalo de nuevo.';

  @override
  String get nearbyFailedSameBackup =>
      'Este Cupcake ya guarda un fragmento de esta billetera. Cada custodio guarda solo uno; elige otro custodio.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'La verificación del dispositivo en el otro teléfono no se completó. Inténtalo de nuevo.';
}
