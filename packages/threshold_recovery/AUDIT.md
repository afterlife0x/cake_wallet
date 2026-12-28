# Audit guide

How to check this SDK: what it promises, what it does not, where the code is and
which test fails if a promise breaks. The [code map](CODE-MAP.md) lists the files.

This is an internal review. Nobody independent has examined the code yet, and no
test can replace that. Everything below can be repeated with the commands in
[Repeat the review](#repeat-the-review).

## Contents

- [Promises and their conditions](#promises-and-their-conditions)
- [What the SDK does not protect against](#what-the-sdk-does-not-protect-against)
- [Trust boundaries](#trust-boundaries)
- [Reading order](#reading-order)
- [Which test covers which property](#which-test-covers-which-property)
- [Repeat the review](#repeat-the-review)
- [Last results](#last-results)

## Promises and their conditions

| Promise | Condition |
|---|---|
| Fewer shares than the threshold say nothing about the key, whatever computing power the attacker has. | The system random generator is sound. If it turns out to be predictable, the attacker still has to guess the key, but the protection is no longer absolute. |
| Recovery returns the right key or an error. | The expected identity is authentic and the host derives it correctly. |
| `recoverRobust` finds the key while enough good files remain. | Always for up to 16 files. Of larger sets it tries 2000 combinations unless `maxAttempts` says otherwise, and the error tells when some were left. |
| A key is wiped only after its shares were read back and rebuilt it. | None. |
| The SDK leaves no copy of a key or share in memory. | Native builds, and only for its own working memory. The results are ordinary memory that the host must wipe, and the garbage collector may have copied them by then. Browsers manage all memory themselves. |
| Run time does not depend on secrets. | Measured on the native build of one processor. Compilers and processors differ. |

## What the SDK does not protect against

- **Anyone with enough shares has the key.** Making new shares does not revoke the
  old ones. After a leak, move the funds to a new key.
- **A checksum is not a signature.** It finds accidents. Anyone can write a share
  with a correct checksum. Only the expected identity tells a real key from another
  one, so `RecoveryEngine.combineShares` alone is not enough: a single dishonest
  holder can shift its result by a chosen amount without being noticed.
- **Format 1 leaks in proportion.** The first half of enough shares gives the first
  half of the key, and one suitable bit of each gives one bit. Treat a partly
  visible share as a lost one.
- **Format 1 does not name the backup.** Shares of two backups with the same
  parameters and label only fail at the identity check.
- **Labels are public and unauthenticated.** They may contain control or
  direction characters. Escape and shorten them before display.
- **The device.** Malware, screenshots, the clipboard, logs, swap files, power or
  radio measurements and a tampered build are outside this package.

## Trust boundaries

The SDK has no network, storage or user interface. It turns byte buffers into
other byte buffers.

- The host owns the files. It stores, sends and displays them, and wipes the ones
  it received from `split`. `recover` consumes the ones it is given.
- The host supplies the expected identity from a source that is independent of the
  shares. Guardians must not be able to change it.
- With `Isolate.run` the host's buffers are copied and the SDK consumes the copies.
  The host has to wipe the originals.
- `derivePublicKey` runs inside the host's trust boundary. It borrows a read-only
  copy of the key and returns a new buffer. Its exceptions propagate from `recover`
  and count as a mismatch in `recoverRobust`.

## Reading order

About 1000 lines of code. No package is needed at run time.

1. **Arithmetic, `lib/src/gf256.dart`.** `multiply` always runs eight rounds with
   masks: no branch and no table depends on a secret. `inverse` is a fixed ladder.
   `sharePoints` draws every coefficient uniformly, including zero. `Interpolation`
   only keeps public coordinates in ordinary memory. `pointsEncode` is the check
   made before a key is wiped.
2. **Randomness, `lib/src/hedged_random.dart`.** Each byte is a byte of
   `Random.secure()` combined by XOR with an HMAC stream keyed by the secret. A
   sound generator keeps the result uniform and independent of the secret, so
   nothing is lost. Without a system generator splitting fails.
3. **Hash, `lib/src/sha256.dart`.** Written here because `package:crypto` leaves
   its input in the managed heap. Tests compare both for every length up to 259.
4. **Memory, `lib/src/memory*.dart`.** `secretBuffer` allocates outside the Dart
   heap, because the collector copies managed buffers and leaves the old bytes
   behind. `zeroize` calls the C library, which the compiler cannot optimize away.
   No such buffer may leave the SDK: it is freed when its isolate ends, even if the
   host has passed it on.
5. **File format, `lib/src/recovery_share.dart`.** `fromBytes` is the parser for
   hostile input. Index zero must stay impossible: such a share would choose the
   secret by itself.
6. **Flow, `lib/src/engine.dart` and `lib/src/facade.dart`.** Follow
   `splitSecret`, `combineShares` and `combineRobust`, and look at every `finally`.
   `_search` and `lib/src/choices.dart` decide which combinations are tried. They
   never decide what is right: only `verifyReconstructedSecret` does.

## Which test covers which property

| Property | Where |
|---|---|
| All 65,536 products and 255 inverses match an independent long division | `core_contract.dart`, `_field` |
| One share of two is uniform for every secret byte, coefficient and index | `core_contract.dart`, `_perfectSecrecy` |
| `split` really uses random polynomials of full degree | `split_contract.dart`, which rebuilds the coefficients from the files |
| Every sufficient subset gives the same key, up to 255 of 255 | `format_contract.dart` |
| Shares and vectors made by Trezor and Privy give the right result | `interop_contract.dart` |
| SHA-256, HMAC and the hedging match published vectors and `package:crypto` | `core_contract.dart`, `_hashes` and `_hedging` |
| Different keys and purposes get unrelated randomness even from a stuck generator | `core_contract.dart`, `_hedging` |
| Any changed byte, truncation or impossible header is refused and the file is named | `hostile_contract.dart`, `_damagedFiles` |
| Shares of another backup, repeated indices and missing shares are named | `hostile_contract.dart`, `_foreignShares` |
| A used or read-only buffer, a wrong key or a careless callback cannot spoil a backup | `hostile_contract.dart`, `_misuse` |
| Damaged, forged, foreign and repeated files cannot stop `recoverRobust` | `hostile_contract.dart`, `_robustRecovery` |
| No key, share, coefficient or hedging key survives in memory, also after errors | `wipe_contract.dart` checks every working buffer, and `memory_test.dart` searches the memory of its own process |
| Results stay valid after the isolate that made them has ended | `isolate_test.dart` |
| No network, storage or other package is reachable from `lib` | `no_network.py` |

What these tests cannot show: that `Random.secure()` is a good generator. Read
`HedgedRandom` and the platform documentation for that.

## Repeat the review

```sh
python3 tool/verify.py                # Every test, in the VM, native and JavaScript
python3 tool/audit/mutate.py          # Breaks lib/ in hundreds of ways, one at a time

mkdir -p build
dart compile exe tool/audit/fuzz.dart -o build/fuzz
build/fuzz 1 20 & build/fuzz 2 20 & wait          # Seed and seconds

dart compile exe tool/audit/timing.dart -o build/timing
build/timing 5                        # Seconds. Alone, on an idle computer

python3 tool/audit/browser.py google-chrome       # Or firefox
python3 tool/audit/phone.py DEVICE --release      # "flutter devices" lists them
```

`mutate.py` fails if the tests miss a fault that `tool/audit/accepted.txt` does not
explain. Read that list too: every line is a claim that a fault is harmless.

CI runs `verify.py` on Linux, macOS and Windows with Dart 3.5.0 and with stable.
For every pull request that changes code, and once a week, it also runs the fault
injection, the fuzzer with new seeds and the tests in Chrome and Firefox.

## Last results

28 December 2026, Apple M1, macOS 26.6, Dart 3.14.0.

| Check | Result |
|---|---|
| `verify.py` | Passes in the VM, as a native executable and as JavaScript |
| `browser.py` | Passes in Chromium 159 as JavaScript and as WebAssembly |
| `phone.py`, iOS 27.2 simulator, debug build | Passes, including the memory search |
| `phone.py`, Android 15 emulator, release build for arm64 | Passes, including the memory search |
| Fault injection | 576 faults: 520 detected, 29 do not compile, 27 explained in `accepted.txt`, none unexplained |
| Fuzzing, 3 seeds of 55 seconds | 2,727,312 files and 649,244 sets: no undocumented error, no wrong key |
| Timing, 6 seconds for each function | \|t\| of 1.7 or less for the library and 0.1 for the control without a leak. The one that leaks on purpose gives 35,385 |
| Memory search | 12 of 12 runs find nothing. With the working buffers in the managed heap, 5 of 6 runs find copies |
| One random bit flipped while sharing | `split` stops in 2000 of 2000 runs |
| Official SLIP-39 vectors | The digest of all 15 valid vectors is right when computed with this arithmetic |
| Slowest search of `recoverRobust` | 0.7 seconds for 16 files, 18 seconds for 255, plus the key derivations |

Not tested: physical phones, Safari, and run times on other processors. The search
for timing differences only covers the computer above. CI repeats the memory search
on Linux and macOS.
