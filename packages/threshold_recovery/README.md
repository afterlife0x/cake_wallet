# Threshold Recovery

Threshold Recovery is a Dart library for splitting a 32-byte secret into shares and recovering it after an identity check. The host supplies the expected identity, key derivation, export protection and storage. Use synthetic data with this development preview.

The [Cake Wallet walkthrough](docs/cake-wallet.md) shows how the integrated [afterlife0x fork](https://github.com/afterlife0x/cake_wallet/tree/main) uses the library in Guardians.

For a reviewer's reading order, see the [code map](CODE-MAP.md) and the [audit guide](AUDIT.md).

## First run

```sh
dart pub get
dart example/recover.dart
dart test/sdk_test.dart
python3 test/no_network.py
```

[The example](example/recover.dart) uses a digest of synthetic bytes to exercise the interface. A wallet should derive the actual public key using its own maintained chain library. Get the expected key from a trusted source independent of the shares. Never publish a digest of a password or a recovery phrase for this purpose.

## Public API

Import `package:threshold_recovery/threshold_recovery.dart`.

| Operation | Contract |
|---|---|
| `ThresholdRecovery.split` | Consumes a writable secret, including on failure. Choose 2 ≤ threshold ≤ total ≤ 255. The shares are read back and must rebuild the secret before it is wiped. The caller owns every returned file. |
| `ThresholdRecovery.inspect` | Reads the file without consuming it. Returns version, index, threshold, total, label and, in format 2, the backup ID. |
| `ThresholdRecovery.recover` | Consumes every supplied file. All of them must be good. Checks structure, checksums, parameters, distinct indices, surplus points and the expected identity. The caller owns the returned secret. |
| `ThresholdRecovery.recoverRobust` | The same, but succeeds while enough good files remain. Also returns the positions of the files that do not fit. Tries every combination for up to 16 files. |
| `zeroize` | Wipes the supplied writable view. Use a finally block for all buffers you own. |

Give `split` the wallet's identity as well, with `expectedPublicKey` and `derivePublicKey`. It then refuses a wrong key before any share exists, and not on the day of the recovery.

The derivation callback receives a borrowed read-only view. Return a fresh public-key buffer. The SDK wipes that buffer. Keep no references to the key or its backing storage. The callback and any code it calls run within the host's trust boundary.

| Exception | Meaning |
|---|---|
| `MalformedShareException` | The file at `position` is not a share. Also a `FormatException`, which `inspect` throws. |
| `CorruptShareException` | The file at `position` is damaged. Without a position, the shares contradict each other: use `recoverRobust`. |
| `IncompatibleSharesException` | The file at `position` belongs to another backup than the first one. Also an `ArgumentError`. |
| `DuplicateShareException` | The file at `position` repeats an index. Also an `ArgumentError`. |
| `InsufficientSharesException` | Only `supplied` of `needed` shares. |
| `IdentityMismatch` | The key is not the expected one. `untried` tells whether a larger `maxAttempts` could help. |

Other invalid arguments raise `ArgumentError`. Exceptions from the derivation callback propagate, except in `recoverRobust`, where they count as a mismatch. Avoid logging files and keys.

## File format

New files use format 2. Format 1 stays readable. The [format description](docs/format.md) is complete enough to write another reader, and [tool/recover.py](tool/recover.py) is one that needs only Python: keep a copy with long-lived backups, in case this SDK is no longer available.

Both formats share the secret byte by byte with polynomials over GF(256) with modulus 0x11b. Format 2 first encodes the secret with OAEP from RFC 8017, together with the header and a random backup ID. Parts of the shares then reveal nothing useful, and forged, mixed or relabelled shares are noticed even without the identity. A file has 151 bytes plus the label, or 70 plus the label in format 1. New labels may use at most 1094 UTF-8 bytes for QR compatibility.

Versions of this SDK before format 2 refuse the new files with a `FormatException`. Until every reader is updated, pass `formatVersion: 1` to `split`.

The label is visible. Escape it before display. A checksum detects accidental damage only: anyone can compute one. Holders who reach the threshold can always build shares of another secret, so authenticate the expected identity independently. Anyone with sufficient shares can recover the value.

`engine.dart` exposes the lower-level `RecoveryEngine` and `RecoveryShare` for hosts that implement their own identity policy. Its raw combination operation omits the public-key check. On native platforms the SDK works on keys and shares outside the managed heap and wipes them. What it returns is ordinary memory, which the garbage collector may copy. Use it and wipe it soon. Strings and other buffers of the host can also leave copies, and browsers manage all memory themselves.

The methods return futures but work synchronously. With forged files `recoverRobust` took up to 0.4 seconds for 16 files and 1 second for 255 on an Apple M1. With format 1 it was 0.7 and 18 seconds, plus one key derivation for each combination. Measure on the target device and use another isolate if needed. `Isolate.run` copies the buffers that its closure uses, and the SDK consumes the copies: wipe the originals yourself.

Fixtures in [the contract tests](test/sdk_test.dart) check both formats independently of the current writer. This preview makes no compatibility claim for other Shamir file formats.

[Format tests](test/format_contract.dart) also build synthetic points by polynomial long division. They cover every sufficient subset for two to five required shares out of five, long labels, large sets and cleanup, in both formats. Run [the benchmark](benchmark/recovery.dart) on each target before choosing a UI scheduling strategy.

## Verify a checkout

```sh
python3 tool/verify.py
```

The [verification script](tool/verify.py) resolves the lockfile and runs analysis, formatting, examples and contracts in the Dart VM and as compiled executables. One of them searches its own memory for leftover secrets. Node with Web Crypto runs the JavaScript build. The [audit guide](AUDIT.md#repeat-the-review) lists the slower checks and runs the same tests in a real browser or on a phone. See [contributing](CONTRIBUTING.md) for prerequisites. Use `--offline` with populated caches.

## Use in another project

For a local checkout next to your app, add this to its `pubspec.yaml`.

```yaml
dependencies:
  threshold_recovery:
    path: ../threshold_recovery
```

Run `dart pub get`. Follow the [public API](#public-api) to connect key derivation and identity verification to your wallet.

For a shared checkout, use a Git dependency pinned to the reviewed commit. Publication to pub.dev is disabled.
