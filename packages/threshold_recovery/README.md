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
| `ThresholdRecovery.split` | Consumes a writable secret, including on failure. Choose 2 ≤ threshold ≤ total ≤ 255. The caller owns every returned file. |
| `ThresholdRecovery.inspect` | Reads the file without consuming it. Returns version, index, threshold, total and label. |
| `ThresholdRecovery.recover` | Takes ownership of every writable file supplied. Checks structure, checksums, parameters, distinct indices, surplus points and the expected identity. The caller owns the returned secret. |
| `zeroize` | Wipes the supplied writable view. Use a finally block for all buffers you own. |

The derivation callback receives a borrowed read-only view. Return a fresh, writable public-key buffer. The SDK wipes that buffer. Keep no references to the key or its backing storage. The callback and any code it calls run within the host's trust boundary.

Malformed input raises `FormatException`, damaged or inconsistent points raise `CorruptShareException`, and an undersized set raises `InsufficientSharesException`. Invalid arguments include repeated indices. An identity mismatch raises `IdentityMismatch`. Exceptions from the host's derivation callback propagate. Avoid logging files and keys.

## File format v1

The first four bytes are version 1, index starting at 1, threshold and total. A big-endian unsigned 16-bit length precedes the UTF-8 label. The next 32 bytes hold the share and the last 32 hold SHA-256 over the first four bytes, label and share. The checksum omits the length field. The minimum size is 70 bytes. New labels may use at most 1175 UTF-8 bytes for QR compatibility. The decoder accepts older labels up to the field limit.

Each byte uses a polynomial over GF(256) with modulus 0x11b. The label is visible. Use a fresh non-sensitive set identifier. A checksum detects accidental damage. Exactly the threshold number of points can interpolate a value even if they came from unrelated sets. Authenticate the expected identity independently. Anyone with sufficient shares can recover the value.

`engine.dart` exposes the lower-level `RecoveryEngine` and `RecoveryShare` for hosts that implement their own identity policy. Its raw combination operation omits the public-key check. Managed runtime copies and immutable strings may survive wiping. Large sets perform significant synchronous work even though the methods return futures. Measure on the target device.

The v1 fixture in [the contract tests](test/sdk_test.dart) checks interpolation and serialization independently of the current writer. This preview makes no compatibility claim for other Shamir file formats.

[Format tests](test/format_contract.dart) also build synthetic points by polynomial long division. They cover every sufficient subset for two to five required shares out of five, legacy labels, large sets and cleanup. Run [the benchmark](benchmark/recovery.dart) on each target before choosing a UI scheduling strategy.

## Verify a checkout

```sh
python3 tool/verify.py
```

The [verification script](tool/verify.py) resolves the lockfile and runs analysis, formatting, examples and contracts in the Dart VM and as compiled executables. Node with Web Crypto runs the JavaScript build. This test host is separate from a real browser. See [contributing](CONTRIBUTING.md) for prerequisites. Use `--offline` with populated caches.

## Use in another project

For a local checkout next to your app, add this to its `pubspec.yaml`.

```yaml
dependencies:
  threshold_recovery:
    path: ../threshold_recovery
```

Run `dart pub get`. Follow the [public API](#public-api) to connect key derivation and identity verification to your wallet.

For a shared checkout, use a Git dependency pinned to the reviewed commit. Publication to pub.dev is disabled.
