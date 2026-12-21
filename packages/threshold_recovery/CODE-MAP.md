# Code map

Repository layout for `threshold_recovery`, a standalone Dart SDK that splits one
32-byte secret over GF(256) and recovers it after an independently supplied
identity check. One line per file stating what it holds, followed by the
library/`part` structure and the public-versus-internal split.

## Contents

- [Repository tree](#repository-tree)
- [Generated versus hand-written](#generated-versus-hand-written)
- [Library and part structure](#library-and-part-structure)
- [Public versus internal surface](#public-versus-internal-surface)

## Repository tree

```
threshold_recovery/
  pubspec.yaml              Package manifest. Single dependency crypto; publish_to: none; SDK >=3.5.0 <4.0.0.
  pubspec.lock              Resolved dependency versions, checked by tool/verify.py --enforce-lockfile.
  analysis_options.yaml     Linter rules (directives_ordering, unawaited_futures, no leading underscores, etc.).
  README.md                 Public overview: API contract table, file format v1, verification command, reference apps.
  AUDIT.md                  Reviewer reading order; ties each security claim to its test. See that file.
  CODE-MAP.md               This file.
  SECURITY.md               How to report a sensitive issue; synthetic-data-only policy.
  CONTRIBUTING.md           Local check command, toolchain versions, review checklist.
  CHANGELOG.md              Unreleased 0.1.0-dev.1 notes.
  LICENSE                   Licence text.
  .gitignore                Ignored paths (build output, .dart_tool).

  lib/
    threshold_recovery.dart Public entry library. Static facade ThresholdRecovery (split/inspect/recover),
                            IdentityMismatch, ShareInfo; re-exports selected engine symbols.
    engine.dart             Lower-level library. Owns RecoveryEngine, the exceptions, PublicKeyDeriver,
                            maxLabelBytes, the constant-time _equal and _validParameters; declares the two parts.
    src/
      recovery_share.dart   part of engine.dart. RecoveryShare value type and the v1 toBytes/fromBytes
                            serialiser, _hashInto checksum, _validate, _decodeLabel (renamed from cake_share.dart).
      shamir_gf256.dart     part of engine.dart. GF(256) arithmetic: _multiply, _inverse, _split, _Interpolation.
      memory.dart           Conditional export selecting the zeroize backend by platform capability.
      memory_native.dart    VM/AOT backend: FFI memset wipe (dart.library.ffi present).
      memory_browser.dart   Browser/Wasm fallback backend: Uint8List.fillRange wipe.

  example/
    recover.dart            Runnable split-then-recover demo with a synthetic SHA-256 identity (demoIdentity).

  benchmark/
    recovery.dart           Median split+recover timing across thresholds 2/3 to 255/255.

  test/
    sdk_test.dart           Public-API contract suite; prints "PASS threshold recovery contracts".
    format_contract.dart    Independent GF(256) fixtures (polynomial long division); 57 recoveries + input bounds.
    no_network.py           Static import-graph check: only an allow-listed set of packages/SDK libraries reachable.

  tool/
    verify.py               One-command checkout verifier (analyse, format, VM, compiled exe, JS/WebCrypto).

  .github/
    workflows/verify.yml    CI running tool/verify.py on ubuntu-24.04 and macos-latest with Node 24.
```

## Generated versus hand-written

Every `.dart` and `.py` file in this package is hand-written. There is no code
generator in the toolchain: no `.g.dart` files, no `build_runner`, no
`built_value`, and no "GENERATED — DO NOT EDIT" header in any source file. The
only occurrence of the word "generated" is the prose comment at
`lib/engine.dart:50` ("Every newly generated share must fit one printable
level-Q QR"), which refers to shares produced at runtime, not to tooling.
`pubspec.lock` and `.dart_tool/package_config.json` are the only machine-produced
artefacts; the lockfile is committed and checked, and `package_config.json` is
build output (git-ignored) that `no_network.py` and `verify.py` read.

## Library and part structure

There are three library compilation units and two `part` files:

- `lib/engine.dart` is a library (`library;` at line 1). It declares
  `part "src/recovery_share.dart"` and `part "src/shamir_gf256.dart"`, so those
  two files share engine.dart's imports and private namespace. They begin with
  `part of "../engine.dart"` and define no imports of their own. engine.dart
  imports `src/memory.dart` and re-exports its `zeroize`.
- `lib/threshold_recovery.dart` is a separate library (`library;` at line 1). It
  `import`s engine.dart and re-exports a curated subset of its symbols.
- `lib/src/memory.dart` is a library that does nothing but conditionally export
  one of the two backends: `export "memory_browser.dart" if (dart.library.ffi)
  "memory_native.dart";`. The native backend is chosen when FFI is available
  (the VM and AOT); the browser backend is the fallback (JS and Wasm). These
  backends are imported, not `part` files.

So the private members prefixed `_` in `recovery_share.dart` and
`shamir_gf256.dart` (for example `_split`, `_Interpolation`, `_hashInto`,
`_equal`) are all visible to each other and to `RecoveryEngine` because they are
parts of the one engine.dart library; they are not visible to
`threshold_recovery.dart`.

## Public versus internal surface

Three concentric layers, from host-facing to internal:

1. `package:threshold_recovery/threshold_recovery.dart` — the recommended entry
   point. Exports the static facade `ThresholdRecovery` (`split`, `inspect`,
   `recover`), the `IdentityMismatch` exception and the `ShareInfo` record
   typedef, and re-exports from engine.dart: `CorruptShareException`,
   `InsufficientSharesException`, `PublicKeyDeriver`, `maxLabelBytes` and
   `zeroize`. This layer always performs the identity check on recovery. It does
   not expose `RecoveryEngine` or `RecoveryShare`.
2. `package:threshold_recovery/engine.dart` — the lower-level library for hosts
   that implement their own identity policy. Importing it additionally exposes
   `RecoveryEngine` (`splitSecret`, `combineShares`, `verifyReconstructedSecret`,
   static `zeroize`) and the `RecoveryShare` value type. Its raw
   `combineShares` performs no public-key check; the host must call
   `verifyReconstructedSecret` itself.
3. `lib/src/` — internals. The two `part` files carry the serialiser and the
   field arithmetic; the three `memory*` files carry the wipe backends. Nothing
   here is intended for direct import by hosts, and the `avoid_relative_lib_imports`
   lint and `no_network.py` guard the boundary.
