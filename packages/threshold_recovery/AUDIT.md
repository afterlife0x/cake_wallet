# Audit guide

Use this guide to review the recovery flow and find the tests that cover it.
See the [code map](CODE-MAP.md) for the repository layout.

## Contents

- [Trust boundaries](#trust-boundaries)
- [Reading order](#reading-order)
- [Property-to-test map](#property-to-test-map)
- [Running every check](#running-every-check)

## Trust boundaries

This SDK has no network, no storage and no UI. It transforms byte buffers in
memory and nothing else. Three facts set the boundary, all visible in the code:

- The host owns the files. `ThresholdRecovery.split`
  (`lib/threshold_recovery.dart:46`) returns buffers the caller owns and must
  wipe; `recover` and `inspect` take host-supplied buffers. Persisting,
  transmitting, displaying and consenting are all outside this package.
- The host supplies the expected identity, and it must be authenticated
  independently of the shares. `recover` requires an `expectedPublicKey` that is
  "borrowed and must come from outside this share set"
  (`lib/threshold_recovery.dart:76-82`). A checksum-passing share proves nothing
  about origin: `ShareInfo` is documented as "Public fields from a
  checksum-checked share. They do not prove its origin"
  (`lib/threshold_recovery.dart:19`). The README states the rule plainly:
  "Authenticate the expected identity independently. Anyone with sufficient
  shares can recover the value."
- The derivation callback runs inside the host's trust boundary. The
  `PublicKeyDeriver` typedef (`lib/engine.dart:24-25`) receives a borrowed
  read-only secret view and must "return a fresh public-key buffer owned by the
  engine"; the engine wipes that buffer in
  `RecoveryEngine.verifyReconstructedSecret` (`lib/engine.dart:136-154`). If no
  deriver is configured, `verifyReconstructedSecret` throws `UnsupportedError`
  rather than skipping the check. Exceptions thrown by the callback propagate.

Everything below the derivation callback is in scope for this audit; the
callback body, the source of the expected key, and file handling are the host's.

## Reading order

1. **Splitting and zeroization-on-consume.**
   `RecoveryEngine.splitSecret` (`lib/engine.dart:34-76`) and the top-level
   `_split` (`lib/src/shamir_gf256.dart:25-45`). Note that the secret is wiped on
   the success path (line 58) and again in `finally` (line 68) so it is consumed
   even on validation failure; partially built shares are disposed if the result
   is not transferred (lines 70-74). `_split` draws per-byte coefficients from
   `Random.secure()` and wipes the coefficient buffer in `finally`. The host
   facade writer is `RecoveryShare.toBytes` / `_hashInto`
   (`lib/src/recovery_share.dart:60-76`, `36-47`).

2. **GF(256) arithmetic and constant-timeness.**
   `lib/src/shamir_gf256.dart`, functions `_multiply` (lines 5-13) and `_inverse`
   (lines 15-23). Read the code, not the comment: `_multiply` runs a fixed eight
   iterations with no data-dependent branch and no table lookup. The conditional
   add is done by masking — `product ^= a & -(b & 1)` — and the reduction by
   `a = ((a << 1) & 255) ^ (0x1b & -(a >> 7))`, i.e. the modulus 0x11b is folded
   in through an arithmetic mask of the top bit rather than an `if`. `_inverse`
   computes x^254 via a fixed square-and-multiply ladder (again fixed-trip, no
   secret branch). Interpolation (`_Interpolation`, lines 49-84) operates only on
   public coordinates (share indices) in its temporary arrays. The
   constant-time equality used for identity and checksum comparison is `_equal`
   (`lib/engine.dart:157-164`), which ORs all byte differences before a single
   compare.

3. **Recovery with the identity check and surplus points.**
   `ThresholdRecovery.recover` (`lib/threshold_recovery.dart:79-115`) →
   `RecoveryEngine.combineShares` (`lib/engine.dart:79-134`) →
   `verifyReconstructedSecret` (`lib/engine.dart:136-154`). In `combineShares`
   every share is `_validate`d first (checksum), then compatibility and distinct
   indices are enforced (lines 91-98), and `InsufficientSharesException` is thrown
   if fewer than the threshold remain (line 101). Surplus shares beyond the
   threshold are each re-evaluated against the interpolated polynomial and must
   match, else `CorruptShareException` (lines 111-122). The reconstructed secret
   is only returned after `recover` confirms it against `expectedPublicKey`;
   otherwise `IdentityMismatch` is thrown (lines 103-106). On every failure path
   the input files, shares and intermediate buffers are wiped.

4. **File format v1.**
   `RecoveryShare.toBytes` and `RecoveryShare.fromBytes`
   (`lib/src/recovery_share.dart:60-108`), with the checksum in `_hashInto`
   (lines 36-47). Layout: byte 0 version (always 1), byte 1 index (1-based),
   byte 2 threshold, byte 3 total, bytes 4-5 big-endian uint16 label length,
   then the UTF-8 label, then 32 share bytes, then a 32-byte SHA-256 checksum.
   Minimum length is 70 bytes (`70 + labelLength`). The checksum covers the
   four header bytes, the label and the share, and deliberately omits the length
   field (`_hashInto` rebuilds `4 + label.length + 32` bytes). `fromBytes`
   rejects a wrong version, a length that disagrees with the declared label
   size, out-of-range parameters (`_validParameters`), an index outside
   `1..total`, and invalid UTF-8; a leading BOM is preserved as label data by
   `_decodeLabel` (lines 111-117). New labels are capped at `maxLabelBytes`
   (1175) by `splitSecret`; `fromBytes` accepts longer legacy labels up to the
   uint16 field limit.

5. **Zeroization across backends.**
   `lib/src/memory.dart` selects the backend: `memory_native.dart` on the VM/AOT
   wipes through an FFI `memset` (`isLeaf`, treated as a dead-store-elimination
   boundary; see its comment), `memory_browser.dart` falls back to
   `Uint8List.fillRange`. Both wipe only the supplied view and accept null.
   `RecoveryShare.dispose` (`lib/src/recovery_share.dart:23-27`) wipes both the
   share bytes and the checksum. The README notes the honest limitation: managed
   runtime copies and immutable strings may survive wiping.

## Property-to-test map

The table pairs each property with an assertion or scenario.

| Property | Test and scenario |
|---|---|
| Every sufficient subset interpolates the same secret, for thresholds 2..5 of 5 (and for large sets 12/16, 128/255, 170/255, 255/255) | `test/format_contract.dart`: the `(t, n)` loop builds points by independent polynomial long division (`_product`, `_sample`), recovers every qualifying subset and asserts `'Recovery'` (result equals the 0..31 fixture). The run prints `PASS 57 independent v1 recoveries and input bounds` — the 57 counts exactly these recoveries. |
| Recovery matches an independent reference implementation (not the SDK's own arithmetic) | `test/format_contract.dart`: `_product` reduces by long division against 0x11b, independent of `shamir_gf256.dart`. Reinforced by the frozen golden vector in `test/sdk_test.dart` ("Frozen v1 encoding of f(x) = 0xff + 0x80 * x"), two base64 v1 shares decoded to all-0xff. |
| Surplus/inconsistent extra points are rejected | `test/format_contract.dart`: the `mismatch` set (third share built with `tag: 1`) is rejected with `CorruptShareException`, and `'Extra share cleanup'` asserts every input buffer was zeroed. The deriver is `throw`-only, proving rejection happens before identity derivation. |
| Secret is consumed (zeroized) on split, including on failure; only the supplied view is wiped | `test/sdk_test.dart`: `check(key.every((b) => b == 0))` after each `split`. `test/format_contract.dart` input-bounds loop asserts `'Only the supplied view should be consumed'` — the sublist is zeroed while the surrounding guard bytes (73) are untouched. |
| Input bounds are rejected with `ArgumentError` | `test/format_contract.dart`: secret sizes 31 and 33, threshold 1, threshold>total, total 256, label `maxLabelBytes + 1`, and lone surrogate `\ud800` each `_reject<ArgumentError>`. |
| Mandatory identity check; empty expected key refused | `test/sdk_test.dart`: `'identity'` flips one byte of the expected key and expects `IdentityMismatch`; `'empty'` passes `Uint8List(0)` and expects `ArgumentError`; `'success'` recovers with `error == null`. |
| Malformed file rejected | `test/sdk_test.dart`: `'format'` sets `files[1][0] = 0` (version byte) and expects `FormatException`. |
| Duplicate index and too-few-shares rejected | `test/sdk_test.dart`: `'duplicate'` (`[files[0], files[0]]`) expects `ArgumentError`; `'few'` (one share) expects `InsufficientSharesException`. |
| Derivation callback receives a borrowed key, its exception propagates, and the borrowed/derived buffers are wiped | `test/sdk_test.dart`: `'callback'` throws inside the deriver and expects `StateError` with `borrowed != null`; after every scenario `check(borrowed?.every((b) => b == 0) ?? true)` and the same for `derived`. |
| Inspection returns correct public fields without consuming the file | `test/sdk_test.dart`: `ThresholdRecovery.inspect(files[1]) == (version: 1, index: 2, threshold: 2, total: 3, label: '雪')`. |
| Label handling: 1175-byte UTF-8 cap, legacy longer labels, BOM preserved, multibyte labels | `test/format_contract.dart`: `'L' * 1176` legacy label is accepted on decode via `inspect`; labels carry a leading `﻿` BOM and emoji; the final `split` of `'雪' * 391 + 'ab'` asserts `file.length == 70 + maxLabelBytes`. |
| No network, storage or disallowed dependency is reachable in production code | `test/no_network.py`: walks the resolved import/export graph from `lib/` (including conditional-import alternates and `part`s) and fails on any package outside the allow list or any non-whitelisted `dart:`/scheme import. Prints `Offline import check passed`. |
| Native and browser wipe backends pass the identical contract | `tool/verify.py`: runs `test/sdk_test.dart` in the VM, as a compiled native executable, and as `-O2` JavaScript under Node with Web Crypto, each requiring the marker `PASS threshold recovery contracts`. |

## Running every check

One command runs everything from the package root:

```sh
python3 tool/verify.py
```

It resolves the lockfile (`dart pub get --enforce-lockfile`), confirms a
standalone Dart package (no Flutter), then runs, in order: `dart analyze
--fatal-infos`; `dart format --set-exit-if-changed` over `lib`, `example`,
`test`, `benchmark`; `python3 test/no_network.py`; `dart example/recover.dart`;
and `test/sdk_test.dart` three ways — in the Dart VM, as a compiled native
executable (`dart compile exe`), and as compiled JavaScript (`dart compile js
-O2`) under Node with a minimal Web Crypto shim — each checked for the completion
marker so an async failure cannot pass silently. Add `--offline` to require
pre-populated pub caches. CI runs the same script on Linux and macOS
(`.github/workflows/verify.yml`).
