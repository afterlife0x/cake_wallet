# Changelog

## Unreleased · 0.1.0-dev.1

* Expose split, inspection and identity-checked recovery for version-one shares.
* Reuse public interpolation weights while checking surplus shares.
* Add independent format fixtures and native and JavaScript contract checks.
* Check that split writes random polynomials of full degree.
* Fix compilation on Dart 3.5 to 3.7 and run CI on the minimum SDK.

Hardening. Files keep the version-one format and older shares stay readable.

* Refuse an all-zero secret. Splitting a buffer that an earlier split had wiped
  silently made a valid backup of the zero key.
* Read the shares back and rebuild the secret before wiping it. `split` can also
  check that the secret matches the wallet's identity.
* Add `recoverRobust`, which recovers despite damaged, forged or foreign files and
  tells which ones do not fit.
* Name the position of the file that causes an error. New exceptions:
  `MalformedShareException`, `IncompatibleSharesException` and
  `DuplicateShareException`. They extend the types thrown before.
* Work on keys and shares outside the managed heap on native platforms. The garbage
  collector and package:crypto used to leave copies behind.
* Combine the system randomness with the secret, so that a predictable generator
  alone does not reveal the key.
* Lend the derivation callback a copy that it cannot use to alter the result.
* Wipe every writable file even if another one is read-only, and refuse read-only
  buffers on native platforms as browsers already did.
* Turn on Apple's data-independent timing during every split and recovery, on macOS
  15.2, iOS 18.2 and later.
* Need no package at run time.
* Add fault injection, fuzzing and timing tools, scripts for real browsers and
  phones, and vectors from other implementations.

Format 2. Older versions of the SDK cannot read it.

* Write format 2 by default. It protects the key when parts of the shares are
  seen, notices forged, mixed and relabelled shares, and gives each backup an ID.
  `formatVersion: 1` keeps writing the old format. Both stay readable.
* Limit new labels to 1094 bytes, so that the larger files still fit one QR code.
* Describe both formats in docs/format.md and add a reader in plain Python.
