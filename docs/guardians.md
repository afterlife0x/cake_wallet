# Guardians

Guardians let a user split the recovery secret of a Monero or Zcash wallet into
`n` shares, give each share to a different person, and recover the wallet from
any `t` of them (`3 <= t <= n <= 255`). On iOS 17+ and Android 12+, a share can
also be handed to a custodian who keeps it in Cupcake.

This document covers the design, the code map, the security model and how the
feature is tested. The binary transport format of exported shares is described
in [`guardian_share_format.md`](guardian_share_format.md).

## 1. User flows

| Flow | Entry point | Authentication |
|---|---|---|
| Create or manage Guardians | Settings → Guardians, Wallet keys → Guardians | Cake PIN through `AuthService.authenticateAction` (`Routes.guardianBackup` is in `_alwaysAuthenticateRoutes`; TOTP when “security and backup” 2FA is on) |
| Set up Guardians for a new wallet | New wallet switch, pre-seed screen | Same session as the seed screen right after creation |
| Recover a wallet | Restore → Guardians (`Routes.guardianRestore`) | None (no wallet exists yet) |
| Hand a share to Cupcake | Guardian card → Set up Cupcake custody | Device owner authentication, reused for up to five minutes |

Exporting a share asks whether to protect it with a passphrase (selected by
default, at least 12 characters). Clearing the option exports the raw share and
shows a warning. On import, each encrypted file or QR asks for its own
passphrase; the last accepted passphrase is tried first and a wrong passphrase
can be retried. QR codes can be scanned with the camera or, on iOS 17+, picked
from Photos.

Guardians are available for software, mainnet wallets: Monero, and Zcash
wallets with a 12- or 24-word seed and no passphrase
(`lib/core/guardian_recovery/guardian_support.dart`). Cupcake custody needs iOS
17+ with Secure Enclave or Android 12+ with a hardware Keystore, and has not run on
a physical Android phone yet; file and QR shares work on every platform.

## 2. Code map

### Cake Wallet

| Path | Responsibility |
|---|---|
| `packages/cake_recovery_engine/` | Shamir over GF(256) and the share formats 1 and 2, from `packages/threshold_recovery/`. No I/O. |
| `lib/core/guardian_recovery/guardian_keys.dart` | Wallet secret derivation, labels, identity commitments, recovery checks. |
| `lib/core/guardian_recovery/guardian_roster.dart` | `GRD1` local archive encoding. |
| `lib/core/guardian_recovery/guardian_archive.dart` | Encrypted local archive, iOS Secure Enclave bridge, rename staging. |
| `lib/core/guardian_recovery/guardian_device_auth.dart` | Device owner confirmation on Android before a share goes to Cupcake. |
| `lib/core/guardian_recovery/guardian_share_file.dart` | Export payload: raw share or `0xC1` encrypted envelope. |
| `lib/core/guardian_recovery/guardian_share_qr.dart` | QR PNG rendering with `qr_flutter`. |
| `lib/core/guardian_recovery/guardian_wallet_access.dart` | What the screen needs from the open wallet; implemented by `WalletKeysViewModel`. |
| `lib/view_model/guardian_backup_view_model.dart` | MobX view model for backup, custody and recovery. |
| `lib/src/screens/guardian_recovery/` | Guardian screen and Cupcake custody wizard. |
| `lib/view_model/wallet_restore_view_model.dart` | Writes the archive for a wallet restored from Guardians, after checking its identity. |
| `lib/core/wallet_loading_service.dart` | Keeps the archive across wallet renames. |
| `ios/Runner/AppDelegate.swift` | `com.cake_wallet/guardians` channel: Secure Enclave sealing, protected staging, document picker. |
| `packages/guardian_transfer/` | Cake Wallet ↔ Cupcake custody protocol, UI and its own localizations. Shared with Cupcake. |

### Cupcake

Cupcake depends on `packages/guardian_transfer` through its
`external/cake_wallet` submodule. Its own changes are the `cupcake-guardian://`
link inbox (`ios/Runner/AppDelegate.swift`, `MainActivity.kt`), resuming a pending setup and the
“Offline Guardians” entry points (`lib/main.dart`, `lib/views/`). Cupcake never
reconstructs a wallet: it stores and returns one encrypted share.

## 3. Cryptography

### 3.1 Shamir

Each of the 32 secret bytes is shared with an independent random polynomial of
degree `t - 1` over GF(256) (modulus `0x11b`). Format 2 first mixes the secret
with random bytes and the header (OAEP) and shares the 97 bytes that result in the
same way. Coefficients come from
`Random.secure()` combined with an HMAC of the secret, x-values are `1..n`,
evaluation uses Horner's method and reconstruction uses Lagrange interpolation
at zero. Before the secret is wiped, the engine rebuilds it from the new shares
and checks its identity with the same function that a recovery uses.
`packages/threshold_recovery` is an exact copy of the
[SDK repository](https://github.com/afterlife0x/threshold_recovery): the tree
hash of the folder is the tree hash of the commit it came from.

`combineShares` checks every supplied share, including those beyond the
threshold, against the same polynomial, rejects duplicate indexes and mismatched
labels, thresholds or counts, and consumes (wipes) every share object even on
failure. The local archive uses it, because all its shares must be right.

`combineRobust` serves the recovery of a wallet. It looks for enough shares that
together give the identity of the label and names the ones that do not fit.

### 3.2 Wallet secret and identity

`GuardianKeys.split` stores a public JSON label in every share:
`[version, kind, setId, restoreHeight, identityCommitment]`.

| Wallet | Version / kind | 32-byte secret | Identity commitment |
|---|---|---|---|
| Monero | `cake-ios-3` / `monero` | private spend key | `SHA-256("Cake Guardians Monero identity v3/" ‖ setId ‖ "/" ‖ primaryAddress)` |
| Zcash | `cake-ios-2` / `zcash-16` or `zcash-32` | BIP39 entropy (16 bytes padded with 16 random bytes, or 32 bytes) | `SHA-256("Cake Guardians commitment v2/" ‖ kind ‖ "/" ‖ setId ‖ "/" ‖ secret)` |
| Legacy | `cake-ios-1` | historical | Monero: clear address. Zcash: needs a separately known seed. |

`cake-ios-*` is a format identifier stored inside existing shares, not a
platform restriction; it cannot be renamed without breaking those shares.
`setId` (16 random bytes) separates two Guardian sets of the same wallet.

Recovery returns wallet material only after the commitment matches. A valid
Shamir reconstruction from substituted shares is therefore rejected.
`GuardianKeys.recoverTolerant` then keeps looking, in its own isolate: with `t`
good shares the wallet is recovered, the user learns which shares do not fit, and
the new archive leaves those out. With fewer, the imported shares stay on screen so
that the user can add another one. A share that does not fit is a hint and not a
proof against its guardian. Monero
recovery additionally shows the address so the user can compare it with a
trusted copy before restoring.

### 3.3 Export envelope

See [`guardian_share_format.md`](guardian_share_format.md): `0xC1 ‖ cake_backup`
v2 payload (PBKDF2-HMAC-SHA512 with 120 000 iterations, XChaCha20-Poly1305), or
the raw share when the user exports without a passphrase.

### 3.4 Local archive

The roster (names, delivery state, custody state) and the shares are stored in
`<wallet dir>/guardians.enc` as a `GRD1` binary:

- iOS: version byte `0x48` followed by ECIES (`eciesEncryptionCofactorVariableIVX963SHA256AESGCM`)
  to a Secure Enclave P-256 key that never leaves this device and works only
  while it is unlocked. Using it shows no prompt. The file has complete
  protection and is excluded from Cake backups and iCloud. Archives with byte
  `0x47` use an earlier key that asks for Face ID or the passcode. They are opened
  once and sealed again with the current key.
- Other platforms: `cake_backup` encrypted with the wallet password (high-entropy
  profile when the password is generated by Cake).

Writes go to a staging file and are renamed into place. Reads are size bounded.
The archive is moved aside during a wallet rename and put back afterwards,
because some wallet services recreate the wallet directory.

### 3.5 Cupcake custody protocol

This section describes iOS. Android implements the same packets with hardware
Keystore keys, see [guardian_transfer on Android](../packages/guardian_transfer/docs/android.md).

Packets are canonical text `cake-guardian.1.<type>.<base64>` (at most 2200
UTF-8 bytes). Sealing uses CryptoKit HPKE `P256_SHA256_AES_GCM_256` in base
mode. The HPKE `info` is the exact request text and the reply starts with
`SHA-256(request)`, so a reply only opens for the request it answers.

1. Cake creates an **offer**: issue day plus 32 random bytes (valid 30 days).
2. Cupcake answers with a **custody-key** reply: the offer plus a new Secure
   Enclave P-256 public key. Both devices display a short code derived from the
   reply; the users compare it in person or on a trusted call.
3. Cake seals `receipt ‖ CakeShare` to that key (**deposit-reply**). Retrying
   the same offer and recipient returns the same envelope; a different share is
   refused.
4. Cupcake checks the binding and the share structure (`Transfer.setID`, which
   knows formats 1 and 2), stores the envelope and returns the **receipt**. Cake
   marks the share delivered when the receipt matches.
5. Recovery: the owner's new device creates a **recovery** request (a fresh
   public key). The custodian compares its code with the owner and returns the
   share sealed to that key (**recovery-reply**).

Secure Enclave keys created by CryptoKit are not Keychain items; their only copy
is the encrypted `dataRepresentation` kept in the vault file
(`Library/GuardianTransfers/vault`, complete protection, excluded from backup).
Removing a record or the file destroys the key.

### 3.6 Share nearby

A Guardian can also be handed over with the phones next to each other. Cake Wallet's "Share nearby" and Cupcake's "Receive nearby" run the same
offer → custody-key → deposit-reply → receipt exchange as §3.5, but over a
`cake_nearby` session (`packages/cake_nearby`, purpose
`cake.guardian.custody/1`) instead of copy, paste and QR codes. Both users
compare five symbols before Cake Wallet seals the share; Cake Wallet still asks
for device owner authentication before sealing and Cupcake before saving. The
HPKE sealing to the custodian's Secure Enclave key is unchanged inside the
encrypted nearby channel. See [`guardian_nearby.md`](guardian_nearby.md) for the
flow, diagrams and threat model, and `packages/cake_nearby/README.md` for the
engine.

## 4. Security model

### Protections

- Opening Guardians for an existing wallet requires the Cake PIN or the biometrics
  enabled in Cake, like showing the seed. Reading the archive and exporting a share
  do not ask again. Sending a share to Cupcake also requires device owner
  authentication.
- Cupcake asks for device owner authentication before opening its custody
  vault. The authorization survives a short trip to Cake Wallet during setup
  and ends after five minutes in the background (`GuardianTransfer.sessionTimeout`).
- The duress wipe deletes the Secure Enclave archive key and the custody vault.
- Shares never enter logs, analytics or preferences. Copied packets are
  local-only on the iOS pasteboard and expire after five minutes.
- Buffers owned by the app are wiped with `zeroize` after use; QR payloads are
  encoded into byte buffers rather than Dart strings.

### Limits

- Anyone holding `t` clear shares can recover the wallet. An unprotected export
  is a clear share; the export dialog says so.
- The CakeShare checksum is not a signature. Authenticity comes from the
  identity commitment checked at recovery.
- The label is public and not authenticated by itself. Shares with another label
  are refused on import, so a guardian who changes it is noticed there.
- A holder of one Monero share who already knows the owner's address can
  confirm that the share belongs to that address through the commitment.
- A recovery request carries no identity. A custodian must recognize the owner
  before returning a Guardian; the Cupcake prompt says so. Persuading `t`
  custodians is equivalent to stealing the wallet.
- The SDK keeps its own copies of keys and shares outside the managed heap and
  wipes them. What the app receives is ordinary Dart memory, so the garbage
  collector, the compiler or UI layers may keep copies. The run time of the
  arithmetic was measured, not proven to be constant.
- QR codes and the clipboard can be observed by the operating system or by
  someone looking at the screen.

## 5. Localization

Cake Wallet strings use the `guardian_*` keys in `res/values/strings_*.arb`
(`S.of(context)`). `guardian_transfer` ships its own ARB files in
`packages/guardian_transfer/lib/l10n/` and `guardianLocalizationsDelegate`,
which both apps register; it accepts every locale and falls back to English.

**Translation coverage: English, Spanish, French and German only.** The other
Cake Wallet languages show the new Guardian strings in English, the existing
fallback for missing keys. To complete them, run Cake's
`tool/append_translation.dart` (or the `tool/utils/translation` helpers) for
the `guardian_*` keys, and add `guardian_<lang>.arb` files to the package
followed by `flutter gen-l10n` in `packages/guardian_transfer`. The included
translations need the usual native-speaker review.

Keep one word for each concept in both sets of files:

| English | Spanish | German | French |
|---|---|---|---|
| share, or the Guardian that Cupcake keeps | fragmento | Anteil | part |
| guardian, the person | guardián | Guardian | gardien |
| custodian | custodio | Verwahrer | dépositaire |
| form of address | tú | Sie | vous |

Placeholders of a `strings_*.arb` text must appear in the same order in every
language: `tool/generate_localization.dart` turns them into positional
parameters in the order in which it finds them.

## 6. Tests

From the Cake Wallet checkout with dependencies resolved:

```sh
flutter test test/guardian_*_test.dart test/cupcake_pending_request_test.dart
(cd packages/guardian_transfer && flutter test)
dart test/guardian_security_check.dart
dart test/guardian_archive_check.dart
dart test/guardian_keys_check.dart
sh packages/cake_recovery_engine/test/run.sh

# Cross-language protocol check (macOS 14+ with Xcode)
xcrun --sdk macosx swiftc packages/guardian_transfer/ios/Classes/Transfer.swift \
  packages/guardian_transfer/ios/Classes/Vault.swift \
  packages/guardian_transfer/test/TransferCheck.swift -o "$TMPDIR/transfer-check"
dart test/cupcake_guardian_check.dart "$TMPDIR/transfer-check"
```

`guardian_share_qr_test.dart` decodes the rendered PNG with an independent
reader when `GUARDIAN_QR_READER` points to an executable that prints the QR
text of the image passed as its argument.

The suite covers 3-of-5 recovery for Monero and 12/24-word Zcash, recovery from
an encrypted file plus a raw file plus an encrypted QR with different
passphrases through the real screen, recovery through the real screen with a
damaged and a forged file among the good ones, wrong and damaged passphrases, legacy
formats, truncation, extra and incompatible shares, commitment failures,
archive storage, the custody protocol in Dart and Swift, and the Cupcake session
timeout.

### Physical device checklist

These require a phone with a passcode and cannot be covered by host tests. For
Android, see also [its checklist](community/ANDROID.md#physical-device-checklist):

- [ ] Create a synthetic 3-of-5 set; any 3 shares recover it and 2 do not.
- [ ] Export with and without a passphrase through Files, AirDrop and Messages;
      cancel the share sheet.
- [ ] Import from Files and from a QR picked in Photos.
- [ ] Hand one share to Cupcake, verify the receipt, return it to a new device.
- [ ] Switch between Cake Wallet and Cupcake during each wizard step; no extra
      prompt within five minutes, a prompt after a longer absence.
- [ ] Cancel Face ID / Touch ID at every protected operation.
- [ ] Rename a Monero and a Zcash wallet that has Guardians and reopen them.
- [ ] Duress PIN wipes the archive key and the custody vault.
- [ ] App switcher snapshot shows no wallet or share data.
