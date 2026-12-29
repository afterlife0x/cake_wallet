# Code map

A standalone Dart SDK that splits a 32-byte secret over GF(256) and recovers it
after an identity check. Every file is written by hand: no code generator is used.
For the order in which to review it, see the [audit guide](AUDIT.md#reading-order).

```
lib/
  threshold_recovery.dart   Recommended entry point. Exports ThresholdRecovery.
  engine.dart               Lower level. Exports RecoveryEngine and RecoveryShare, for hosts with
                            their own identity policy.
  src/
    facade.dart             ThresholdRecovery with split, inspect, recover and recoverRobust,
                            which always check the identity.
    engine.dart             RecoveryEngine. combineShares does not check the identity.
    recovery_share.dart     One share, and reading and writing its file.
    gf256.dart              Field arithmetic, sharing, interpolation and the check after sharing.
    oaep.dart               The encoding that format 2 shares instead of the bare secret.
    hedged_random.dart      System randomness strengthened with the secret.
    sha256.dart             SHA-256 and HMAC that wipe their working memory.
    choices.dart            Which combinations robust recovery tries.
    exceptions.dart         Every typed error.
    memory.dart             secretBuffer and zeroize. Selects one of the next two files.
    memory_native.dart      Native memory and steady timing through the C library.
    memory_browser.dart     Managed memory, for JavaScript and Wasm.

docs/format.md              Complete description of the share files.
docs/cake-wallet.md         How the Cake Wallet fork uses the SDK.

example/recover.dart        Splits and recovers a synthetic key.
benchmark/recovery.dart     Recovery time from 2/3 to 255/255.

test/
  sdk_test.dart             Runs every contract below and prints the final marker.
  core_contract.dart        Arithmetic, secrecy, hashes, randomness and combinations.
  format_contract.dart      Recovery of independently written files, and input bounds.
  split_contract.dart       Rebuilds the polynomials from the files that split writes.
  hostile_contract.dart     Damaged, forged and foreign files, misuse, robust recovery.
  interop_contract.dart     Vectors and shares made by Trezor and Privy.
  wipe_contract.dart        Every working buffer is zero afterwards. Runs in a build that
                            keeps track of them.
  memory_test.dart          Native program that searches its own memory for secrets.
  isolate_test.dart         Results outlive the isolate that made them.
  support.dart              Second implementation of the arithmetic and the file formats.
  recover_test.py           Recovers files written by the SDK with tool/recover.py.
  print_shares.dart         Writes those files.
  no_network.py             Fails if lib/ can reach a network, storage or another package.

tool/
  recover.py                Recovers a key without the SDK, for emergencies.
  verify.py                 Runs all of the above. CI runs the same script.
  audit/mutate.py           Breaks lib/ in one way at a time and lists what no test notices.
  audit/accepted.txt        Faults that no test can notice, each with the reason.
  audit/fuzz.dart           Hostile files against the public API, for as long as you like.
  audit/timing.dart         Statistical test for run times that depend on secrets.
  audit/browser.py          Runs the tests in a real browser.
  audit/phone.py            Runs the tests and the memory search on a phone.
```

Only the two libraries directly under `lib/` are meant for hosts. Both export the
exceptions, `PublicKeyDeriver`, `maxLabelBytes` and `zeroize`.
Files under `lib/src/` may change without notice.
