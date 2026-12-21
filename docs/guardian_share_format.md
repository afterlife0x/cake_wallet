# Guardian share transport format

A manually exported Guardian share (`.cake` file or QR code) is one of:

| First byte | Content |
|---|---|
| `0x01` | Raw `CakeShare` v1 binary (see `packages/cake_recovery_engine/README.md`). |
| `0xC1` | Encrypted envelope: `0xC1 ‖ cake_backup v2 payload`. |

The export dialog selects **Protect with a passphrase** by default. With the
option selected, the share is encrypted with `cake_backup.encrypt` using the
user's passphrase (at least 12 characters): PBKDF2-HMAC-SHA512 with 120 000
iterations and a random salt, then XChaCha20-Poly1305. The decrypted payload is
the same `CakeShare` v1 binary. The passphrase must be sent separately from the
file or QR. When the user clears the option, the raw share is exported and the
dialog warns that anyone who obtains it holds that share. One share never
reveals the wallet; `t` shares do.

A QR code contains the padded Base64url text of the bytes above, error
correction level Q. Labels of new shares are limited to 1175 UTF-8 bytes so
that a raw share fits one version 40 QR code.

On import Cake reads the first byte. Raw shares are imported directly. For each
encrypted file or QR, Cake first tries the last passphrase that opened a share
on the same screen and otherwise asks for this share's passphrase, keeping the
dialog open after a wrong passphrase. A wrong passphrase and a modified
ciphertext are indistinguishable (`GuardianSharePassphraseException`); a
malformed envelope is reported as damaged. In every case the `CakeShare`
checksum and, at recovery, the wallet identity commitment are verified.

Cupcake custody does not use this format; it uses the HPKE protocol described
in [`guardians.md`](guardians.md).
