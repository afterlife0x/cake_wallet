import 'dart:typed_data';

import 'package:cake_backup/backup.dart' as backup;
import 'package:cake_recovery_engine/cake_recovery_engine.dart';

/// The passphrase did not open an encrypted Guardian share. The AEAD cannot
/// distinguish a wrong passphrase from a modified ciphertext.
final class GuardianSharePassphraseException implements Exception {
  const GuardianSharePassphraseException();
}

/// Transport format for manually exported Guardian shares.
///
/// A share is exported either as the raw CakeShare v1 binary or, when the user
/// chooses a passphrase, inside an encrypted envelope. The underlying [backup]
/// payload is authenticated (XChaCha20-Poly1305) and uses the low-entropy
/// password version because the passphrase is chosen by the user. The envelope
/// byte keeps encrypted shares distinct from the raw CakeShare v1 format.
final class GuardianShareFile {
  static const encryptedVersion = 0xC1;
  static const minPassphraseLength = 12;
  static const maxPlaintextBytes = 1245;
  static const maxEncryptedBytes = 1600;

  static bool isEncrypted(Uint8List bytes) =>
      bytes.isNotEmpty && bytes.first == encryptedVersion;

  /// Serializes [share] for a file or QR. Without [passphrase] the result is the
  /// raw CakeShare v1 binary. The caller owns and must zeroize the result.
  static Future<Uint8List> export(CakeShare share, {String? passphrase}) async =>
      passphrase == null ? share.toBytes() : encrypt(share, passphrase);

  static Future<Uint8List> encrypt(CakeShare share, String passphrase) async {
    if (passphrase.length < minPassphraseLength) {
      throw ArgumentError(
          'Guardian share passphrase must be at least $minPassphraseLength characters');
    }
    final plaintext = share.toBytes();
    Uint8List? payload;
    try {
      payload = await backup.encrypt(passphrase, plaintext);
      final envelope = Uint8List(payload.length + 1)..[0] = encryptedVersion;
      envelope.setAll(1, payload);
      if (envelope.length > maxEncryptedBytes) {
        zeroize(envelope);
        throw const FormatException('Encrypted guardian share is too large');
      }
      return envelope;
    } finally {
      zeroize(plaintext);
      zeroize(payload);
    }
  }

  /// Throws [GuardianSharePassphraseException] when [passphrase] does not open
  /// the envelope and [FormatException] when the envelope is damaged.
  static Future<Uint8List> decrypt(Uint8List envelope, String passphrase) async {
    if (!isEncrypted(envelope) || envelope.length > maxEncryptedBytes) {
      throw const FormatException('Invalid encrypted guardian share');
    }
    final payload = Uint8List.sublistView(envelope, 1);
    final Uint8List plaintext;
    try {
      plaintext = await backup.decrypt(passphrase, payload);
    } on backup.FailedDecryption {
      throw const GuardianSharePassphraseException();
    } on Exception {
      // BadChecksum, BadDataLength and BadProtocolVersion: damaged envelope.
      throw const FormatException('Invalid encrypted guardian share');
    }
    if (plaintext.length > maxPlaintextBytes) {
      zeroize(plaintext);
      throw const FormatException('Invalid encrypted guardian share');
    }
    return plaintext;
  }
}
