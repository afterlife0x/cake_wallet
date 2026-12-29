# guardian_transfer on Android

Status: implemented, verified off-device (JVM, CryptoKit cross-test, Gradle, Flutter
tests). Not yet run on a physical Android device. See "What still needs a physical device".

The iOS implementation (`ios/Classes/*.swift`) is the reference and was not modified. Android
follows the same method channel (`cake.guardian.transfer`), the same packet and envelope
formats, the same vault rules, and the same error codes.

## Design

```
Dart (lib/guardian_transfer.dart, unchanged API)
  │  MethodChannel "cake.guardian.transfer"
  ▼
GuardianTransferPlugin.java   channel, threads, error mapping, copy/openLink/authorize/wipe
  ├─ Operations.java          port of run() in GuardianTransferPlugin.swift (pure Java)
  │    ├─ Transfer.java       port of Transfer.swift: packets, offers, HPKE envelope (pure Java)
  │    ├─ Hpke.java           RFC 9180 base mode, P-256/HKDF-SHA256/AES-256-GCM (pure Java)
  │    ├─ VaultModel.java     port of Vault.swift's model and rules (pure Java)
  │    └─ Json.java           strict RFC 8259 parser and encoder (pure Java)
  ├─ RecipientKeys.java       AndroidKeyStore P-256 PURPOSE_AGREE_KEY keys, ECDH in the Keystore
  ├─ VaultStore.java          AES-256-GCM vault file (Keystore key), AtomicFile, file lock
  └─ DeviceAuth.java          BiometricPrompt and the 600 s plugin session
```

Only the last three files and the plugin import Android classes. Everything that decides
bytes on the wire is plain Java and runs in JVM unit tests and against CryptoKit.

### HPKE parameters (must stay identical to iOS)

| Item | Value | Swift location |
|---|---|---|
| Suite | `HPKE.Ciphersuite.P256_SHA256_AES_GCM_256` = KEM 0x0010 (DHKEM(P-256, HKDF-SHA256)), KDF 0x0001 (HKDF-SHA256), AEAD 0x0002 (AES-256-GCM) | `Transfer.swift:9` |
| Mode | Base (0x00): `HPKE.Sender(recipientKey:ciphersuite:info:)` / `HPKE.Recipient(privateKey:ciphersuite:info:encapsulatedKey:)` | `Transfer.swift:65`, `:85` |
| info | UTF-8 bytes of the complete request packet text (`cake-guardian.1.<purpose>.<b64>`) | `Transfer.swift:65`, `:87` |
| AAD | empty: `sender.seal(payload)` / `recipient.open(ciphertext)` | `Transfer.swift:66`, `:88` |
| Messages per context | one (sequence 0) | `Transfer.swift:66`, `:88` |
| Envelope | SHA-256(info) (32) ‖ enc (65, X9.63 uncompressed) ‖ ciphertext ‖ tag (16) | `Transfer.swift:67-68`, `:82-88` |
| Envelope packet | `cake-guardian.1.<purpose>-reply.` + standard Base64 with padding | `Transfer.swift:68` |

`Hpke.java` implements LabeledExtract/LabeledExpand, ExtractAndExpand, Encap/Decap and the
key schedule from RFC 9180 sections 4 to 5.2. The empty HKDF salt is 32 zero bytes (RFC 5869).
The nonce is base_nonce XOR I2OSP(seq, 12). Received public keys must be 65 bytes, start with
0x04, and lie on the curve. They are checked before use.

### Recipient keys (`RecipientKeys.java`)

| | iOS | Android |
|---|---|---|
| Key | CryptoKit `SecureEnclave.P256.KeyAgreement.PrivateKey` | AndroidKeyStore EC `secp256r1`, `PURPOSE_AGREE_KEY` (API 31+) |
| Hardware | Secure Enclave | StrongBox when the device has it, else the TEE. Created with `setIsStrongBoxBacked(true)`; on `ProviderException` (includes `StrongBoxUnavailableException`) created again in the TEE. After creation, `KeyInfo.getSecurityLevel()` must be `TRUSTED_ENVIRONMENT` or `STRONGBOX`, otherwise the key is deleted and the call fails with `unavailable`. |
| `available` | `SecureEnclave.isAvailable` on iOS 17+ | API ≥ 31 and a probe P-256 agree key (`guardian_transfer.probe`, no auth, deleted at once) reports a hardware security level. Emulators report false. |
| ECDH | inside the Secure Enclave | `KeyAgreement.getInstance("ECDH", "AndroidKeyStore")`: the private key never leaves the TEE or StrongBox |
| Access control | `SecAccessControlCreateWithFlags(kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .userPresence])` (`GuardianTransferPlugin.swift:341-343`) | `setUserAuthenticationRequired(true)`, `setUserAuthenticationParameters(600, AUTH_BIOMETRIC_STRONG \| AUTH_DEVICE_CREDENTIAL)`, `setInvalidatedByBiometricEnrollment(false)`, `setUnlockedDeviceRequired(true)` on API 35+ |
| Passcode removed | key becomes unusable (`WhenPasscodeSet`) | auth-bound keys are permanently invalidated when the secure lock screen is removed. They cannot be created without one. |
| New fingerprint or face | key stays valid (`.userPresence`, not `biometryCurrentSet`) | key stays valid (`setInvalidatedByBiometricEnrollment(false)`) |
| Storage of the key | encrypted `dataRepresentation` inside the vault | Keystore alias `guardian_transfer.agree.v1.<32 hex>`. The vault stores the alias. Aliases not in the vault are swept after every save (`retainOnly`). |
| Pending limit | 512 (`GuardianTransferPlugin.swift:340`) | 512 (`Operations.java`) |

`setUnlockedDeviceRequired` is applied only from Android 15, for the same reason given in
cake_multisig `KeyStoreBridge.java`: the platform advises against it on 12 to 14.

### User authentication (`DeviceAuth.java`)

| | iOS | Android |
|---|---|---|
| `authorize` | `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` (biometry or passcode). Success stores the context as the session. | framework `BiometricPrompt` with `BIOMETRIC_STRONG \| DEVICE_CREDENTIAL`. Success starts the plugin session. |
| Reason | at most 120 characters, default "Access Offline Guardians" | same |
| No passcode | `passcodeNotSet` error | `passcodeNotSet` error (`KeyguardManager.isDeviceSecure()` false, or `BIOMETRIC_ERROR_NO_DEVICE_CREDENTIAL`) |
| Session | the evaluated `LAContext`, at most 600 s (`sessionLifetime`, `GuardianTransferPlugin.swift:50`), ended by `endSession` | plugin session, at most 600 s (`elapsedRealtime`), ended by `endSession` and by `wipe` |
| Key use in a session | passes the session context to the Secure Enclave key | runs directly. The Keystore accepts the authentication for 600 s. |
| Key use outside a session, or the system refuses the session | `authenticated()`: runs once more with a fresh `LAContext`, which prompts (`GuardianTransferPlugin.swift:92-99`). The fresh context does not become the session. | shows the prompt and runs once more. A `UserNotAuthenticatedException` after that is `authentication`. The prompt does not start a session. |
| Concurrency | key work on one serial `DispatchQueue` | key work on one executor thread. Concurrent prompt requests share one prompt. |

Deviations from iOS, by design of the Android Keystore:

1. **The Keystore's own 600 s window cannot be revoked.** iOS invalidates the `LAContext` on
   `endSession`. Android has no API to end a time-bound Keystore authorization early. The
   plugin therefore never uses a key on the strength of the Keystore window alone: every key
   use outside its own session shows a prompt first. The only difference is in time: a key
   stays usable for up to 600 s after the last authentication, but only by this app's code.
2. **A recent device unlock also counts.** For time-bound keys, Android treats unlocking
   the device with the credential or a strong biometric as an authentication. The plugin's
   own session and prompt rule (point 1) keeps the user-visible behaviour the same as iOS:
   no Guardian is opened without this app's prompt or a session started from it.
3. **Class 2 (weak) biometrics are not accepted** by the plugin or the keys. Devices with only
   a weak face unlock use the device credential. iOS has no such class.
4. **`setUnlockedDeviceRequired` exists only on API 35+**. Below that, the vault key and the
   recipient keys can be used while the screen is locked, if the app runs and the 600 s
   window is open. iOS `complete` file protection has no such gap.

### Vault storage (`VaultStore.java`)

| | iOS | Android |
|---|---|---|
| Location | `Library/GuardianTransfers/vault`, excluded from backup (`GuardianTransferPlugin.swift:13-21`) | `noBackupFilesDir/guardian_transfer/vault` (never backed up or transferred) |
| Protection | `FileProtectionType.complete` | AES-256-GCM under the Keystore key `guardian_transfer.vault.v1` (TEE or StrongBox, checked with `getSecurityLevel`; unlocked device required on 35+). Layout `"GTV1"` ‖ IV (12) ‖ ciphertext ‖ tag (16), AAD = the alias. |
| Writes | `.atomic` | `AtomicFile` (write to `.new`, rename) |
| Concurrency | serial `DispatchQueue` | single static executor + `FileLock` on `noBackupFilesDir/guardian_transfer.lock` |
| Unreadable file | storage error | storage error. A file that cannot be decrypted (or whose key is gone) is never replaced without an error. |
| Plaintext | memory only | memory only. Decrypted buffers and payloads are zeroed after use, except the recovery share returned to Dart. |

The Guardians inside the vault are HPKE envelopes. Opening one needs the user-authenticated
recipient key, so a copy of the vault file and its Keystore key opens nothing without
the user.

### Wipe

`wipe` works on every Android version (also below API 31, where everything else returns
`unsupported`):

1. end the plugin session;
2. under the file lock, delete the vault file and its folder, then every Keystore alias
   starting with `guardian_transfer.` (vault key, recipient keys, probe). Both steps always
   run. The result counts as clean only when the folder and every alias are gone.

Failure returns `storage`. iOS deletes the vault file, which holds the only copy of every
Secure Enclave key (`GuardianTransferPlugin.swift:258-266`).

Cake Wallet's duress login (`lib/core/auth_service.dart`) now runs on Android, each step
in its own `try`:

1. end the Cake Wallet guardian confirmation session;
2. `GuardianTransfer.endSession()`;
3. native `wipe`. This step is not gated on `available`: the native wipe also cleans up after
   a device that lost hardware support.

The iOS block and its order did not change. The Android multisig wipe follows, as before.
The Cake Wallet Guardian archive (`guardians.cake` in the wallet directory) is encrypted
with the wallet password. The duress flow deletes it with the wallet directories.

### Other methods

| Method | iOS | Android |
|---|---|---|
| `copy` | pasteboard, local only, expires after 300 s | clipboard with `EXTRA_IS_SENSITIVE` (API 33+). Cleared after 300 s if the clip is still ours. Android has no clipboard expiry. |
| `openLink` | only `cupcake-guardian://import/…` | same check, `ACTION_VIEW`. Returns false when no app handles it. |
| `qr` | `CIQRCodeGenerator` PNG | drawn in Dart (`lib/src/guardian_qr.dart`, package `qr` 3.0.2): error correction M, 4-module quiet zone, 8 px per module. The native method returns notImplemented. |
| `photo` (QR from a saved image) | PHPicker + Vision | not offered. `GuardianTransfer.canOpenQrImage` is false on Android; the sheet keeps the camera and the clipboard. |
| `fingerprint`, `inspectImport`, `activeSetup`, `setupProgress`, `importDates`, `pending`, `offer`, `answerOffer`, `request`, `outgoing`, `send`, `accept`, `list`, `return`, `receipt`, `forget` | `run()` in `GuardianTransferPlugin.swift` | `Operations.java`: same checks in the same order, same error codes |

Error mapping: `Transfer.Failure` → its code (`invalid`, `duplicate`, `unavailable`, `expired`,
`wrongDevice`, `wrongInvitation`, `alreadyImported`, `sameBackup` with the id as details);
prompt refused or Keystore not authenticated → `authentication`; no hardware → `unavailable`;
unreadable vault or I/O → `storage`; anything else → `deviceOperation`.

## Dart and app changes

- `lib/guardian_transfer.dart`: `available`, `authorize` and `endSession` reach the plugin on
  Android as on iOS. Other platforms never call the channel. `canOpenQrImage` is iOS only.
  The QR image is drawn in Dart on Android. Unchanged on iOS.
- Cake Wallet `lib/core/guardian_recovery/guardian_device_auth.dart`: on Android, the device
  owner confirms with `local_auth_android` (biometric or screen lock) before Guardians are
  opened or exported:
  - `GuardianArchive.read()`: iOS `guardianChannel` `authorize`;
  - `_download` and `_export` after the protection dialog: iOS native `download`/`stage`;
  - `prepareCupcake`: iOS `authorize`.

  The confirmation is reused for 5 minutes, as on iOS. It ends when the app is paused and on
  a duress wipe. Android may accept a class 2 biometric here. On iOS this check is
  `.deviceOwnerAuthentication`. The archive stays encrypted with the wallet password either
  way.
- Cake Wallet `_readGuardianQr` offers the image option only when `canOpenQrImage`.

## Verification evidence (20 Dec 2026, off-device)

| Check | Command or setup | Result |
|---|---|---|
| RFC 9180 official vectors | `HpkeVectorsTest` on plain JDK 17 (javac + JUnit 4.13.2), with the bundled vector (`src/test/resources/rfc9180-p256-sha256-aes256gcm-base.json`, the only base/0x0010/0x0001/0x0002 entry of the CFRG `test-vectors.json`, SHA-256 `61fc662f…3ede6`) and with the full file | DeriveKeyPair, pkR/pkE, enc, shared_secret, key schedule, **257 encryptions and 3 exports match**. Tampering and invalid points are rejected. |
| JVM unit tests | `HpkeVectorsTest` (3), `TransferTest` (6, includes a port of `test/TransferCheck.swift`), `OperationsTest` (2) | 11/11 pass on plain JDK 17 and under Gradle |
| CryptoKit cross-test, both directions | `swiftc -O` on the **unmodified** `Transfer.swift` + `Vault.swift` with a harness, against the Java classes | ALL PHASES OK. Covered: raw HPKE Swift→Java and Java→Swift with empty and non-empty AAD; tamper and missing-AAD rejected; iOS `Vault.send` envelope → Android `accept`, receipt equals proof; Android `send` → iOS `Transfer.open`, receipt equals proof; wrong invitation rejected; recovery both ways with a one-time key; iOS → Android custody → Android `return` → iOS; fingerprints, set IDs and offer validation match. |
| JVM unit tests, 29 Dec 2026 | The same, with every test that uses a share repeated for share formats 1 and 2 | 19/19 pass on plain JDK 17 |
| Android compile + unit tests | Gradle 9.5.0 wrapper, AGP 9.3.1, `--offline`, `:guardian_transfer:compileDebugJavaWithJavac :guardian_transfer:testDebugUnitTest --rerun-tasks` | BUILD SUCCESSFUL. HpkeVectorsTest 3/3, TransferTest 6/6, OperationsTest 2/2. |
| Flutter | `flutter test` and `flutter analyze` in this package | 3/3 tests pass. Analyze reports 0 errors and 0 warnings (lint infos only). |

The Gradle run used a scratch settings project that includes this `android/` folder unchanged.
The shared preview app could not be configured with this package added: a transitive
`path_provider_android` failed to configure under AGP 9. The failure was in that
dependency, not in this plugin.

## What still needs a physical device (Android 12+)

1. `available` is true on a real phone. Key creation lands in StrongBox where present and in
   the TEE otherwise. StrongBox implementations differ: some refuse P-256 key agreement, and
   the TEE fallback covers that.
2. Keystore ECDH with an auth-bound key: in a session, outside a session (prompt, then retry),
   and after the 600 s window (`UserNotAuthenticatedException` → prompt → retry).
3. BiometricPrompt with strong biometrics, with the device credential, with cancel, and
   with a device that has no screen lock (`passcodeNotSet`).
4. Removing the screen lock invalidates the keys (Guardians become unreadable; expected and
   the same as iOS). Enrolling a new fingerprint does not.
5. A real cross-device handoff, iPhone ↔ Android, over QR and over Nearby (iOS LAN build).
6. Killing the app during key creation and during a vault save: no orphan key survives the
   next save, and the vault stays readable.
7. The clipboard is cleared after 300 s. The sensitive flag hides the preview on 13+.
8. Android 15+: vault and keys are refused while the device is locked.
9. Duress PIN on Android removes the vault file and every `guardian_transfer.` alias.

## Known gaps

- Cupcake pins Cake Wallet as a submodule (`external/cake_wallet`). It gets the Android plugin
  only after a submodule update (or a local, gitignored `pubspec_overrides.yaml`). Cupcake's
  Android side of `cupcake-guardian://import/` links now exists in its working tree: a VIEW
  intent filter, the `cupcake.guardian.links` inbox in `MainActivity.kt` (same limits as the
  iOS inbox) and the setup resume in `main.dart` on Android too. It compiles but has not run
  on a device yet.
- QR from a saved image is iOS only.
