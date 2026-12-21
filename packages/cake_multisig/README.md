# Monero multisig for Flutter

Development preview. Use synthetic groups and test chains. This adapter shares the screens, device storage, discovery and signing flow between Cake Wallet and Cupcake. Start with the [independent Dart and Rust SDK](../monero_multisig/README.md) to use the core with another host.

## Entry points

| Surface | Purpose |
|---|---|
| [multisig_app.dart](lib/multisig_app.dart) | Application store, dashboard and navigation |
| [cake_multisig.dart](lib/cake_multisig.dart) | Native initialization, key store, group transport and advanced SDK exports |
| [Store](lib/src/app/store.dart) | Host permissions, durable group files, locking and reopening |
| [Nearby integration](lib/src/group/nearby.dart) | Exchange between members using the [Nearby adapter](../cake_nearby/README.md) |
| [Android plugin](android/src/main) | Android Keystore, system document picker and native key handoff |
| [iOS plugin](ios/Classes) | Platform key operations and the native interface |

The adapter exports some implementation types. Pin the SDK, adapter, generated bindings, native archive and bridge version together. The underlying group format belongs to this project. Compatibility with other multisig implementations has not been established.

## Integrating a host

1. Call `CakeMultisig.ensureInitialized()` before using the native layer. Provide a private application directory and one `MultisigStore` per directory. The [Cake Wallet host](../../lib/multisig/multisig_host.dart) shows how to supply the node policy, payment authorization and branding.
2. Keep the chosen network, roster, quorum and identity visible. Every participant must verify the complete roster and the same group information on their own screen.
3. Require explicit payment approval after displaying destination, amount, fee and network. Keep the state that records active signing operations across process restarts. A timeout leaves the outcome uncertain. Reconcile group and chain state before deciding whether to retry.
4. Lock the store when required by the host. Discard its open objects after locking. Native work that already started can finish, and independent copies of exported backups remain outside the store.
5. Exercise restoration with disposable material before relying on any backup. Account for separately held member backups and for the loss of the device’s storage key.

## Building on Android

Follow the [Android setup and device checks](../../docs/community/ANDROID.md).
The [Gradle task](android/build.gradle) builds the Rust library and the key
handoff shim for each ABI. The host must authorize access and serialize
keystore calls on one Flutter isolate. A device without hardware-backed AES
cannot create a multisig vault. The SDK simulation can still run with synthetic keys.

## Building on iOS

Keep `cake_multisig`, `monero_multisig`, `cake_nearby` and `nearby_protocol` as siblings under `packages/`. The [podspec](ios/cake_multisig.podspec) invokes the [locked Cargo build](../monero_multisig/tool/build-ios.sh). Install the Rust targets for the architectures you build. The `rust` link is a convenience for existing tools.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
cd packages/cake_multisig
flutter pub get
cargo build --manifest-path ../monero_multisig/rust/Cargo.toml --release --locked -p monero_multisig_ffi
export MONERO_MULTISIG_DYLIB="$PWD/../monero_multisig/rust/target/release/libmonero_multisig_ffi.dylib"
flutter test test/bridge_test.dart test/store_test.dart test/group_test.dart test/nearby_test.dart test/share_test.dart
```

These commands assume macOS and Cargo’s default target directory. See the [integration notes](../../docs/multisig.md) for node and device tests. An in-memory radio cannot establish that discovery, permissions or physical proximity work on two phones.
