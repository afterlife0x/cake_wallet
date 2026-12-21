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
  String get verifyWithContactTitle => 'Verifica con tu contacto';

  @override
  String get cancel => 'Cancelar';

  @override
  String get codesMatch => 'Los códigos coinciden';

  @override
  String get done => 'Hecho';

  @override
  String get requestAnotherGuardian => 'Solicitar otro tutor';

  @override
  String get separateRequestPerGuardian => 'Utilice una solicitud separada para cada tutor.';

  @override
  String get showPendingQrAgain => 'Mostrar QR pendiente nuevamente';

  @override
  String get recoveryRequest => 'Solicitud de recuperación';

  @override
  String get couldNotSavePlace =>
      'No se pudo guardar tu lugar. Puede reabrir el mensaje desde el siguiente paso.';

  @override
  String get couldNotDisplayMessage =>
      'No se pudo mostrar el mensaje. Vuelve a abrirlo para intentarlo de nuevo.';

  @override
  String get qrUnavailable => 'QR no disponible. Aún puedes copiar este mensaje.';

  @override
  String get replyCode => 'Código de respuesta';

  @override
  String get deliveryCode => 'Código de entrega';

  @override
  String get verificationCode => 'Código de verificación';

  @override
  String get keepCupcakeOffline =>
      'Para mantener a Cupcake desconectado, fotografíe este QR con un teléfono independiente.';

  @override
  String get shareLink => 'Compartir enlace';

  @override
  String get couldNotShareLink => 'No se pudo compartir el enlace. Intente copiar el enlace.';

  @override
  String get copyMessage => 'Copiar mensaje';

  @override
  String get copyLink => 'Copiar enlace';

  @override
  String get copiedToClipboard => 'Copiado al portapapeles';

  @override
  String get couldNotCopy => 'No se pudo copiar. Intentar otra vez.';

  @override
  String get openInCupcake => 'Abierto en Magdalena';

  @override
  String get couldNotOpenCupcake => 'No se pudo abrir Cupcake. Comprueba que esté instalado.';

  @override
  String get shareQrImage => 'Compartir imagen QR';

  @override
  String get couldNotShareQrImage => 'No se pudo compartir la imagen QR.';

  @override
  String get checkRecoveryRequestError =>
      'Comprueba que se trata de una solicitud de recuperación del propietario original y vuelve a intentarlo.';

  @override
  String get couldNotCompleteAction =>
      'No se pudo completar esta acción. Verifique la contraseña de su dispositivo e inténtelo nuevamente.';

  @override
  String verifyRecoveryRequestPrompt(String name) {
    return 'Compare este código con $name en persona o en una llamada confiable separada. Devuelve un Guardián solo a su propietario original: cualquiera que recolecte suficientes Guardianes puede quedarse con la billetera.';
  }

  @override
  String get encryptedGuardianForRecovery => 'Guardián cifrado para recuperación';

  @override
  String deleteGuardianTitle(String name) {
    return '¿Eliminar The Guardian de $name?';
  }

  @override
  String get deleteGuardianWarning =>
      'The owner may need this copy to recover their wallet. Consulte con ellos antes de eliminarlo.';

  @override
  String get keepGuardian => 'Mantener guardián';

  @override
  String get deleteFromDevice => 'Eliminar de este dispositivo';

  @override
  String get custodyReceipt => 'Recibo de custodia';

  @override
  String importedOn(String date) {
    return 'Importado · $date';
  }

  @override
  String get getRecoveryRequestTitle => 'Obtenga una solicitud de recuperación del propietario';

  @override
  String get getRecoveryRequestInstructions =>
      'Pídale al propietario original que elija Solicitar tutor de Cupcake en Cake Wallet. Cuando envíen su solicitud de recuperación, péguela aquí o escanee su QR. Comparará un código antes de devolver una copia cifrada.';

  @override
  String get pasteRecoveryRequest => 'Pegar solicitud de recuperación';

  @override
  String get scanRecoveryRequest => 'Solicitud de recuperación de escaneo';

  @override
  String get savedGuardianInstructions =>
      'Guardado en este dispositivo. Conserve este Guardián hasta que el propietario lo necesite para recuperar su billetera.';

  @override
  String get returnToOwner => 'Volver al propietario';

  @override
  String get showCustodyReceipt => 'Mostrar recibo de custodia';

  @override
  String get returnGuardian => 'Guardián del regreso';

  @override
  String get guardianDetails => 'Detalles del tutor';

  @override
  String get offlineGuardians => 'Guardianes sin conexión';

  @override
  String get receiveFromCakeWallet => 'Recibir de Cake Wallet';

  @override
  String get receiveFromCakeWalletInstructions =>
      'Utilice la invitación o Guardian cifrado que le envió el propietario.';

  @override
  String get setUpGuardian => 'Configurar un tutor';

  @override
  String inProgressCount(int count) {
    return 'En curso ($count)';
  }

  @override
  String get expiredSetup => 'Configuración caducada';

  @override
  String get continueGuardianSetup => 'Continuar con la configuración de Guardian';

  @override
  String pendingSetupDetails(String code, String created, String expires) {
    return 'Responder $code\nCreado · $created\nExpira · $expires';
  }

  @override
  String expiredSetupDetails(String code, String created, String expires) {
    return 'Responder $code\nCreado · $created\nCaducado · $expires';
  }

  @override
  String get savedGuardians => 'Guardianes salvados';

  @override
  String get noSavedGuardians => 'Aquí aparecerán los guardianes que guardas para otras personas.';

  @override
  String savedGuardianSubtitle(String date, String id) {
    return 'Importado · $date\nCopia de seguridad $id';
  }

  @override
  String get dateNotRecorded => 'Fecha no registrada';

  @override
  String invitationExpiresDates(String created, String expires) {
    return 'Invitación creada · $created UTC\nLa invitación caduca · $expires';
  }

  @override
  String invitationExpiredDates(String created, String expires) {
    return 'Invitación creada · $created UTC\nLa invitación expiró · $expires';
  }

  @override
  String get errorInvitationExpired =>
      'Esta invitación ha caducado. Pídele al propietario una nueva invitación en Cake Wallet.';

  @override
  String get errorAlreadyImported =>
      'Ya importado. Abre este Guardian en Guardianes Guardados para mostrar su recibo.';

  @override
  String get errorWrongDevice =>
      'No hay respuesta coincidente en este dispositivo. Abra la entrega en el Cupcake que creó la respuesta.';

  @override
  String get errorWrongInvitation =>
      'Esta entrega pertenece a una invitación diferente. Solicite The Guardian encriptado para esta respuesta.';

  @override
  String get errorSameBackup =>
      'Cupcake ya tiene un Guardián de esta copia de seguridad. El Guardián existente está a salvo. Utilice un custodio diferente para otra acción.';

  @override
  String get errorAuthentication =>
      'La verificación del dispositivo no finalizó. Desbloquea el iPhone y vuelve a intentarlo.';

  @override
  String get errorStorage =>
      'Cupcake no pudo acceder a su almacenamiento protegido. Desbloquea el iPhone y vuelve a intentarlo.';

  @override
  String get errorInvalidMessage =>
      'Este mensaje no se pudo verificar. Pídele al propietario que vuelva a compartir el mensaje original.';

  @override
  String get errorDeviceOperation =>
      'El dispositivo no pudo completar la operación. Desbloquea el iPhone y vuelve a intentarlo.';

  @override
  String get errorCouldNotSave =>
      'No se pudo salvar a este Guardián. Verifique su contraseña e inténtelo nuevamente.';

  @override
  String get errorCheckLink =>
      'Consulta el enlace o QR de Cake Wallet. La entrega debe coincidir con esta invitación de Cupcake.';

  @override
  String get errorExpectDelivery =>
      'Pregúntale al propietario por el Guardián cifrado creado con tu respuesta.';

  @override
  String get errorAlreadyImportedGuardian => 'Este Guardian ya ha sido importado.';

  @override
  String get errorCopyOrShowQr =>
      'No se pudo copiar. Inténtalo de nuevo o muestra el QR al propietario.';

  @override
  String get stepInvitation => 'Invitación a la custodia del tutor';

  @override
  String get stepReply => 'Responder a Cake Wallet';

  @override
  String get stepDelivery => 'Reciba el Guardián cifrado';

  @override
  String get stepVerify => 'Verificar y guardar Guardian';

  @override
  String get stepSaved => 'Guardián salvado';

  @override
  String get createReply => 'Crear respuesta';

  @override
  String get continueAction => 'Continuar';

  @override
  String get saveGuardian => 'Salvar guardián';

  @override
  String get guardianSetup => 'Configuración del guardián';

  @override
  String get savedOnThisDevice => 'Guardado en este dispositivo';

  @override
  String get setupComplete => 'Configuración completa';

  @override
  String stepOfFour(int step) {
    return 'Paso $step de 4';
  }

  @override
  String get existingGuardian => 'Tutor existente';

  @override
  String get sendReceiptInstructions =>
      'Envíe este recibo al propietario para que Cake Wallet pueda confirmar la custodia.';

  @override
  String get sendReplyInstructions =>
      'Envía tu respuesta al propietario o muéstrale este QR. Compare el código en una llamada de confianza o en persona.';

  @override
  String get openInvitationInstructions =>
      'Abra, pegue o escanee la invitación del propietario de la billetera.';

  @override
  String get createReplyInstructions =>
      'Crea una respuesta para que el propietario pueda cifrar un guardián para este cupcake.';

  @override
  String get waitForDeliveryInstructions =>
      'Espere a que el propietario envíe el Guardian cifrado. Abre su enlace, pégalo aquí o escanea su QR.';

  @override
  String get replyCodeCompareWithCake => 'Código de respuesta · comparar con Cake Wallet';

  @override
  String get pasteLink => 'Pegar enlace';

  @override
  String get showReplyAgain => 'Mostrar respuesta nuevamente';

  @override
  String get matchDeliveryCodeInstructions =>
      'Haga coincidir el código de entrega en Cake Wallet del propietario, en persona o en una llamada confiable separada.';

  @override
  String validUntil(String date) {
    return 'Válido hasta · $date';
  }

  @override
  String get theCodesMatch => 'Los códigos coinciden';

  @override
  String get localNameLabel => 'Nombre local del propietario o billetera';

  @override
  String get viewSavedGuardian => 'Ver guardián guardado';

  @override
  String get copiedCopyAgain => 'Copiado · Copiar de nuevo';

  @override
  String get close => 'Cerca';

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
      'Pide a tu contacto que abra Cupcake y elija Recibir cerca.';

  @override
  String get nearbySearchingHintReceive =>
      'Pide al propietario que elija Compartir cerca en Cake Wallet.';

  @override
  String get nearbyFound => 'Junta los teléfonos';

  @override
  String get nearbyFoundHint => 'Toca suavemente la parte superior de ambos teléfonos.';

  @override
  String get nearbyConnectManually => 'Conectar sin tocar';

  @override
  String get nearbyLinking => 'Conectando de forma segura…';

  @override
  String get nearbyVerifyTitle => '¿Muestran los dos teléfonos los mismos símbolos?';

  @override
  String get nearbyVerifyHint =>
      'Confirma solo si los símbolos son idénticos en ambas pantallas. Si no coinciden, alguien podría estar intentando interceptar el Guardian.';

  @override
  String get nearbyCodesMatch => 'Coinciden';

  @override
  String get nearbyCodesDiffer => 'No coinciden';

  @override
  String get nearbyWaitingForOther => 'Esperando a que el otro teléfono confirme…';

  @override
  String get nearbyWorkingSend => 'Enviando el Guardian cifrado…';

  @override
  String get nearbyWorkingReceive => 'Guardando el Guardian…';

  @override
  String get nearbyDoneSend => 'Guardado en Cupcake correctamente';

  @override
  String get nearbyDoneSendHint => 'Cupcake ha guardado el Guardian y ha devuelto su recibo.';

  @override
  String get nearbyDoneReceive => 'Guardian guardado correctamente';

  @override
  String get nearbyDoneReceiveHint =>
      'Consérvalo hasta que el propietario lo necesite para recuperar su cartera.';

  @override
  String get nearbyNameTitle => '¿De quién es este Guardian?';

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
      'El otro teléfono no está preparado para recibir un Guardian.';

  @override
  String get nearbyFailedOperation =>
      'No se ha podido compartir el Guardian. Comprueba la autenticación del dispositivo e inténtalo de nuevo.';

  @override
  String get nearbyFailedDisconnected =>
      'El otro teléfono se ha desconectado. Mantén ambas apps abiertas e inténtalo de nuevo.';

  @override
  String get nearbyFailedSameBackup =>
      'Este Cupcake ya guarda un Guardian de esta cartera. Cada custodio guarda solo uno; elige otro custodio.';

  @override
  String get nearbyFailedPeerAuthentication =>
      'La verificación del dispositivo en el otro teléfono no se completó. Inténtalo de nuevo.';
}
