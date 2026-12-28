# cake_recovery_engine

Compatibility adapter for [Threshold Recovery](../threshold_recovery/README.md). The aliases preserve the original Guardian API. MobX actions in Cake Wallet use the exported class name `RecoveryShare` so the generator can resolve generic parameter types. Existing callers can still use `CakeShare`. New integrations can use the SDK directly.

Offline Shamir secret sharing for 32-byte wallet secrets. Cake Wallet uses it to
split a wallet recovery secret into Guardian shares and to reconstruct it from
any `t` of `n` shares. The package performs no I/O: no network, storage, logs or
telemetry.

## API and memory ownership

| Call | Ownership |
|---|---|
| `splitSecret(secret:, threshold:, totalShares:, userLabel:, expectedPublicKey:)` | Consumes and wipes the writable 32-byte `secret`, also on invalid parameters. Refuses an all-zero secret and, with `expectedPublicKey`, a secret of another identity. Rebuilds the secret from the new shares before wiping it. Returns `CakeShare` objects owned by the caller. |
| `share.shareBytes`, `share.checksum`, `share.toBytes()` | Each call returns a new buffer. The caller wipes it with `zeroize` after use. |
| `CakeShare.fromBytes(bytes)` | Validates structure and checksum and copies the content. The caller keeps and wipes `bytes`. |
| `combineShares(shares)` | Consumes **every** supplied share, including on failure. Shares beyond the threshold are checked against the same polynomial before the secret is returned. |
| `combineRobust(shares, expectedPublicKey)` | The same although some shares were changed, as long as enough good ones remain. Needs `derivePublicKey`. Returns the secret and the positions that do not fit it. |
| `share.dispose()` | Wipes the share. Idempotent. |
| `verifyReconstructedSecret(secret, expectedPublicKey)` | Optional check through a chain-specific `derivePublicKey` adapter. |

Parameters: `2 <= t <= n <= 255`. Cake Wallet applies a stricter application
policy of `t >= 3`. New labels are limited to `maxLabelBytes` (1175 UTF-8 bytes)
so that one share always fits a single version 40 level-Q QR code.

### Recovery contract

The format carries the label in clear text. Keep wallet secrets and names
out of it. Assign a unique set identifier in the application and verify the
recovered identity against a trusted reference before using the result.
Exactly `t` points define a polynomial even when they came from different
sets with identical labels. Extra points are a consistency check. They
cannot establish who produced the shares. `combineRobust` tries combinations
until one matches the trusted identity.

Errors carry the position of the share that causes them when it is known:
`CorruptShareException`, `IncompatibleSharesException`, `DuplicateShareException`.

The engine accepts legacy labels that fit the two-byte length field. The
1,175-byte limit applies when creating shares. Check the final encoded size
again if adding an encryption envelope or other framing. The engine is
synchronous CPU work behind a Future. Benchmark maximum sets on the target
device before processing large batches on a UI isolate.

## CakeShare v1 format

All integers are big-endian. Size is `70 + L` bytes.

| Offset | Bytes | Field |
|---:|---:|---|
| 0 | 1 | Format version, `1` |
| 1 | 1 | Share index `i`, `1..n` |
| 2 | 1 | Threshold `t` |
| 3 | 1 | Total shares `n` |
| 4 | 2 | Label length `L` |
| 6 | `L` | UTF-8 label |
| 6 + L | 32 | Shamir value `f(i)` |
| 38 + L | 32 | SHA-256 of `version‖index‖t‖n‖label‖value` |

The checksum detects accidental corruption only. It is not a signature: wallet
identity must be verified by the caller (Cake Wallet's `GuardianKeys` checks a
domain-separated identity commitment before returning wallet material).

## Algorithm

Each secret byte is shared independently with a random polynomial of degree
`t - 1` over GF(256) (modulus `x^8 + x^4 + x^3 + x + 1`). Coefficients come from
`Random.secure()` combined with an HMAC of the secret, so that a predictable
generator alone does not reveal it. x-values are `1..n`, evaluation uses Horner's
method and reconstruction uses Lagrange interpolation at zero. Field
multiplication runs a fixed eight rounds without secret-indexed tables.

## Wiping limits

`zeroize` overwrites the supplied view through a leaf FFI call to `memset`
on native platforms and uses `fillRange` in the browser. On native platforms the
engine keeps its working copies outside the managed heap, where the garbage
collector cannot duplicate them. Dart gives no guarantee about buffers that the
host receives, compiler temporaries or UI layers, and Dart does not guarantee
constant-time execution.

## Tests

```sh
dart pub get
sh test/run.sh
dart example/recovery.dart
```

`test/no_network.py` checks that production code imports only `dart:core`,
`dart:convert`, `dart:math`, `dart:typed_data` and `dart:ffi`, and no package.
`test/corruption_test.dart` injects corruption into extra shares and checks
that every buffer is wiped after a failure.

MIT licensed.
