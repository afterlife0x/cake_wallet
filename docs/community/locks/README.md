# Flutter 3.50.1 dependency snapshots

The main lockfile follows the upstream multi-currency setup. The snapshots here allow reviewers to reproduce the additional local dependency checks with Flutter 3.50.1 and Dart 3.14.0. Use a disposable checkout of `main`. Follow the [upstream instructions](../../../UPSTREAM.md) to prepare Reown, Torch and the native dependencies. For the default Cake Wallet flavor, use the complete list of coins from [the iOS configuration](../../../scripts/ios/app_config.sh) and `full.lock`. To reproduce the Monero flavor, run these commands from the root.

```sh
dart tool/generate_pubspec.dart
dart tool/configure.dart --monero
cp docs/community/locks/monero.lock pubspec.lock
flutter pub get --enforce-lockfile
dart tool/generate_localization.dart
dart run build_runner build
```

These lockfiles cover Dart dependencies. The release applications also need platform bindings, local service configuration, native archives and signing. The multi-currency snapshot was resolved locally. Compiling that flavor additionally requires generated Decred bindings. The reference branches do not include service credentials or signing profiles.
