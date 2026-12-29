# Share file format

Everything needed to read a share without this SDK. [tool/recover.py](../tool/recover.py)
does it with Python's standard library alone, and the tests run it on files that the
SDK wrote. Keep a copy of both next to a long-lived backup.

New files use format 2. Format 1 stays readable.

## Layout

Numbers are unsigned. The label length is big-endian.

| Field | Format 1 | Format 2 |
|---|---|---|
| Version | 1 byte: 1 | 1 byte: 2 |
| Index of this share, from 1 | 1 byte | 1 byte |
| Threshold | 1 byte | 1 byte |
| Total number of shares | 1 byte | 1 byte |
| Backup ID, random and equal in every share of the backup | absent | 16 bytes |
| Label length | 2 bytes | 2 bytes |
| Label, UTF-8 | up to 65,535 bytes | up to 65,535 bytes |
| Points | 32 bytes | 97 bytes |
| SHA-256 checksum | 32 bytes | 32 bytes |

The checksum of format 2 covers every byte before it. That of format 1 leaves out the
two bytes of the label length.

A reader must refuse a file unless its length matches exactly, 2 ≤ threshold ≤ total,
1 ≤ index ≤ total, the label is valid UTF-8 and the checksum is right. Index 0 is
where the payload lies, so accepting it would let a share choose the secret. The
writer limits labels to 1094 bytes, so that a file fits one QR code (version 40,
level Q) as padded Base64url.

## Points

A payload is shared byte by byte. For each payload byte there is a polynomial over
GF(256), modulo x⁸ + x⁴ + x³ + x + 1, of degree threshold − 1. The payload byte is its
constant term and all other coefficients are independent uniform random bytes. Share
*i* holds the values of all polynomials at x = *i*.

To recover, take as many shares as the threshold, all with the same version,
threshold, total, backup ID and label and with different indices. Interpolate every
byte at x = 0.

## Payload

In format 1 the payload is the 32-byte secret.

In format 2 it is EME-OAEP from [RFC 8017, section 7.1.1](https://www.rfc-editor.org/rfc/rfc8017#section-7.1.1),
without the leading zero byte:

* the hash is SHA-256 and the mask function is MGF1 with SHA-256;
* the encoded message has 98 bytes, so the padding string is empty;
* the OAEP label is the file from its first byte to the end of the share label, with
  the index set to zero.

Written out, with ‖ for concatenation:

```
body    = SHA-256(OAEP label) ‖ 01 ‖ secret                          65 bytes
masked  = body xor (SHA-256(seed ‖ 00000000) ‖ SHA-256(seed ‖ 00000001) ‖ …)
payload = (seed xor SHA-256(masked ‖ 00000000)) ‖ masked             97 bytes
```

The seed is 32 random bytes. After decoding, a wrong digest or marker means that the
shares do not belong together or that a header was changed.

## What format 2 adds

| Situation | Format 1 | Format 2 |
|---|---|---|
| Fewer shares than the threshold | Reveal nothing, whatever the computing power | The same |
| Part of every share is seen, such as half of each printout | Reveals the same part of the secret | Reveals nothing useful while 16 or more payload bytes stay unknown |
| One holder supplies a forged share | Shifts the secret by a chosen amount. Only the identity check notices | Noticed by the shares themselves |
| Shares of two backups are mixed | Only the identity check notices, unless the parameters or labels differ | The file is named |
| The total or the label is changed in every file | Not noticed | Noticed |
| Smallest file | 70 bytes | 151 bytes |

OAEP serves as an all-or-nothing transform, not as encryption: whoever has enough
complete shares can undo it. Its use for this purpose was analysed by
[Boyko (CRYPTO 1999)](https://dblp.dagstuhl.de/rec/conf/crypto/Boyko99.html) for an ideal hash
function. The first row of the table does not depend on that analysis or on SHA-256.

Holders who together reach the threshold can always build a consistent backup of
another secret. The identity check of the wallet therefore stays mandatory.
