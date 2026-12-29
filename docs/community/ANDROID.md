# Android

Android setup for the Guardians, Nearby, Multisig and Cupcake custody features of this fork, and the checks that need a phone. Run everything in a disposable checkout and on devices that hold no real wallet. Use synthetic seeds and addresses only.

Status (21 Dec 2026): both applications build into APKs and start on an Android 15 emulator.
* Cake Wallet: Monero-only debug, Flutter 3.41.9 and its own Gradle 8.14.4 / AGP 8.9.1. Walked: PIN, new wallet with Guardians, Settings → Guardians, `.cake` export to the system share sheet.
* Cupcake: release arm64, Flutter 3.50.1 after its [AGP 9 migration](#cupcake). Walked: onboarding, PIN, new Monero wallet and seed check, wallet list, `cupcake-guardian://` links, the Multisig entry without a screen lock.
* The SDK packages and the Nearby and Multisig plugins also run in an Android test app, and `guardian_transfer` passes its JVM tests.
* Nothing below has run on a physical Android phone.

## Toolchain

* The release builds use the builder image `ghcr.io/cake-tech/cake_wallet:debian13-flutter3.41.9-ndkr28-go1.24.1-ruststablenightly` ([Android build guide](../builds/ANDROID.md)). Cake Wallet pins Gradle 8.14.4, Android Gradle Plugin 8.9.1 and Kotlin 2.3.20. Cupcake pins Gradle 9.5.0, Android Gradle Plugin 9.3.3, Kotlin 2.4.20 and NDK 29.0.14206865.
* Flutter 3.50.1 (Cupcake's `.fvmrc` pin) refuses Gradle older than 9.3.1, the Android Gradle Plugin older than 9.1.1 and Kotlin older than 2.4.10. Build Cake Wallet with the builder image's Flutter 3.41.9, which matches its pins. Cupcake's `pubspec.lock` needs Flutter 3.47 or newer (Dart 3.13), so Cupcake moved to AGP 9 instead.
* Cupcake's AGP 9 migration, all in `android/` and working with JDK 17:
  * Gradle 9.5.0, AGP 9.3.3 and Kotlin 2.4.20. AGP 9.3.1 is not enough: its lint crashes on JDK 17 (`NoSuchMethodError: List.removeLast()`), fixed in 9.3.2.
  * `android.builtInKotlin=false` and `android.newDsl=false`, as Flutter's migrator writes them, because Flutter plugins still apply `kotlin-android`.
  * `compileSdk` raised to 36 for plugins below 34 (`bdk_flutter`): the 3.50.1 embedding brings androidx libraries that require it.
  * An `exec` for plugin projects, because Gradle 9 removed `Project.exec` and the cargokit scripts of `bdk_flutter` and `zkool` call it.
* Cake Wallet stays on AGP 8. A trial with AGP 9 needed the same changes, plus a replacement for `jcenter()` (`uni_links`) and `-P android.r8.proguardAndroidTxt.disallowed=false`.
* Install JDK 17, Android SDK 36, NDK 28.2.13676358, Go, and the Rust targets `aarch64-linux-android`, `armv7-linux-androideabi` and `x86_64-linux-android`. In debug builds cargokit also compiles its plugins for `i686-linux-android` and `x86_64-linux-android` and adds the missing rustup target itself. Put `~/.cargo/bin` before Homebrew in `PATH` so that cargo sees the rustup targets.
* Plan for at least 10 GB of free disk. Each plugin's `buildscript` adds its own Android Gradle Plugin and Kotlin plugin to the classpath: about 20 AGP versions (1.7 GB of downloads) and several GB of Gradle's instrumented-jar cache. Even without those copies, a Monero-only debug build of Cake Wallet with Flutter 3.41.9 used 4.2 GB in its first five minutes (Gradle cache 1.5 GB, Maven downloads 0.5 GB, `build/` 1.1 GB) before it reached the app module. The debug Flutter engine for arm64 alone is a 171 MB jar that Gradle extracts to about 600 MB.
* On a machine with 8 GB of RAM, run one Gradle build at a time with the emulator stopped. Cap the Gradle heap in `~/.gradle/gradle.properties`: `org.gradle.jvmargs=-Xmx3g -XX:MaxMetaspaceSize=768m`, `org.gradle.workers.max=2`, `kotlin.daemon.jvmargs=-Xmx1g`. Set `CARGO_BUILD_JOBS=2`. macOS keeps its swap files on the same disk: during a 90-second Cake Wallet build on such a machine, swap grew by two 1 GB files, so budget for swap as well as build files.

## Native libraries

The Monero, Wownero, Zano, MWEB, Decred, Tor and WalletConnect libraries come from the official release instead of a local cross-compilation:

1. Download `Cake_Wallet_v6.7.0-arm64-v8a.apk`, `SHA256SUMS` and `SHA256SUMS.asc` from the v6.7.0 release.
2. Check the APK against `SHA256SUMS`: `cf0f85fd1f4d1bd2bd288cec46b522b575a23f4cee5c87e5df263bc5eee9dede`.
3. Verify `SHA256SUMS.asc` in an isolated keyring with the Cake Wallet release key `22F5 6E80 9E09 4449 89AF A8E0 23FE 0560 9FFB 3E7C`, fetched from both cakewallet.com and keys.openpgp.org. The signature checked on 20 Dec 2026 was good, made on 16 Dec 2026.
4. Extract `lib/arm64-v8a/*.so` and copy the files to the gitignored locations below.

| Library | SHA-256 (from the APK) | Destination |
|---|---|---|
| `libmonero_wallet2_api_c.so` | `a672b49ae677a6ae4062840f5a22dcfdff94c2c66af311d04e23f042e33561ca` | `android/app/src/main/jniLibs/arm64-v8a/` (Cake Wallet and Cupcake) |
| `libwownero_wallet2_api_c.so` | `7cd0721ac4328d5657b28860153a226ef70344acdad02f90fe55752b289d79d2` | Cake Wallet `android/app/src/main/jniLibs/arm64-v8a/` (full coin set only) |
| `libzano_wallet2_api_c.so` | `95719afddabd630168fa95cc3fa8299c29fce810e95ab5f3e870143f42d53c42` | Cake Wallet `android/app/src/main/jniLibs/arm64-v8a/` (full coin set only) |
| `libmweb.so` | `8142338205702db8d9bb6dab1b4808641322500e91612e4e1f88ebf078a1155c` | `cw_mweb/android/src/main/jniLibs/arm64-v8a/` |
| `libdcrwallet.so` | `60aa67473dd0080b542467147b7f7745e33d610a8328caee6d3d409762337aa2` | `cw_decred/android/libs/arm64-v8a/` |

The wallet2 API header checksums inside these libraries match the fork's `monero.dart`, so `checkIfMoneroCIsFine` should accept them. This was checked statically, not yet in a running app. All of them have 16 KB aligned segments. The Monero-only build needs only the first one.

`libtorch.so` (Tor) and `libuniffi_yttrium.so` (WalletConnect) come with the `torch_dart` and `reown_flutter` packages that `scripts/prepare_torch.sh` and `scripts/prepare_reown.sh` fetch into `scripts/`. The 20 Dec run reused those two packages from an earlier checkout. The Multisig libraries (`libmonero_multisig_ffi.so`, `libmultisig_keystore.so`) are always built from source by the [cake_multisig Gradle task](../../packages/cake_multisig/android/build.gradle) for arm64-v8a, armeabi-v7a and x86_64. cargokit builds `dnssec_proof`, `payjoin`, `zkool` and the other Rust plugins from source; the release libraries do not match this revision's bindings.

## Cake Wallet

A Monero-only debug build covers Guardians, Nearby and Multisig. Run from the repository root.

```sh
cd scripts/android && source ./app_env.sh cakewallet && ./app_properties.sh && ./app_icon.sh && ./manifest.sh true && cd ../..
cp -f pubspec_description.yaml pubspec.yaml && flutter pub get && dart run tool/generate_pubspec.dart && flutter pub get
dart run tool/configure.dart --monero
(cd scripts/android && source ./app_env.sh cakewallet && ./inject_app_details.sh)
for p in cw_core cw_monero; do (cd $p && flutter pub get && dart run build_runner build --delete-conflicting-outputs); done
flutter pub get && dart run build_runner build --delete-conflicting-outputs
dart run tool/generate_localization.dart && dart run tool/generate_new_secrets.dart && ./compile_graphics.sh
scripts/android/generate_dev_keystore.sh
dart run tool/generate_android_key_properties.dart keyAlias=testKey storeFile=key.jks storePassword=test@cake_wallet keyPassword=test@cake_wallet
flutter build apk --debug --target-platform android-arm64 --dart-define=CAKE_ANDROID_MULTISIG=true
```

* These steps produced a 137 MB debug APK on 20 Dec 2026 with Flutter 3.41.9, started with 13 GB free. The first build took about a minute once the Gradle cache was warm.
* `CakeImageWidget` loads `<asset>.svg.vec` for every asset SVG, but `compile_graphics.sh` only compiles `res/pictures` into `assets/new-ui`. The welcome screen's `assets/images/*.svg` therefore have no `.vec`. The local build compiled them with `dart run vector_graphics_compiler --input-dir <copy of the missing SVGs> --out-dir assets/images`. Those 78 generated files are untracked; do not commit them.
* `configure.dart` rewrites `analysis_options.yaml`, and `flutter pub get` rewrites `pubspec.lock` for the chosen coins. Both files are tracked. Restore them before committing.
* The development keystore is for local builds only. Do not install a development build over a real wallet.

## Cupcake

Cupcake includes Cake Wallet, with the Android plugins, as the submodule `external/cake_wallet`. To build against another checkout of this fork, point the shared packages at it with a gitignored `pubspec_overrides.yaml`:

```yaml
# Replaces the dependency_overrides of pubspec.yaml as a whole, so repeat them here.
dependency_overrides:
  web: ^0.5.0
  intl: 0.20.2
  flutter_rust_bridge: 2.11.1
  bdk_flutter:
    git:
      url: https://github.com/MrCyjaneK/bdk-flutter.git
      ref: 43532b1436f7f76d72ba67bd4428cd0a81cae145
  guardian_transfer:
    path: ../cake_wallet/packages/guardian_transfer
  cake_multisig:
    path: ../cake_wallet/packages/cake_multisig
```

Without the repeated `intl` override, resolution fails with "zkool from git is incompatible with bitcoin_base from git".

```sh
printf 'storePassword=hunter1\nkeyPassword=hunter1\nkeyAlias=upload\nstoreFile=../../.tooling/debug-keystore.jks\n' > android/key.properties
flutter pub get && flutter gen-l10n && dart run flutter_gen:flutter_gen_command && dart run build_runner build
flutter build apk --debug --target-platform android-arm64 --dart-define=CAKE_ANDROID_MULTISIG=true
```

* `cw_mweb` also needs its generated `lib/generated_bindings.g.dart` (gitignored).
* zkool and bdk are compiled from source by cargokit in every Cupcake build, whatever coins are enabled. This is the longest step.
* `.tooling/prepare_dev.sh` and `format.sh` run `dart fix --apply` and `dart format` on tracked sources. Run the individual commands above instead when you only need a build.
* The `ndkVersion` line pins NDK 29.0.14206865. Install that NDK or change the line locally. `rive_common` asks for NDK 25.1.8937393 unless the build passes `-P rive.ndk.version=<installed version>`.
* Run the code generation of the [README](https://github.com/afterlife0x/cupcake#readme) first (`flutter gen-l10n`, `flutter_gen`, `build_runner`), or the Dart compile step fails on `lib/gen/assets.gen.dart`.
* A release build for arm64 (`flutter build apk --release --target-platform android-arm64 --dart-define=CAKE_ANDROID_MULTISIG=true -P rive.ndk.version=28.2.13676358`) took 18 minutes on an 8 GB Mac, nearly all of it Rust. `build/` reached 7.4 GB (zkool 3.4 GB), and the APK is 219 MB.
* Biometric unlock keeps a copy of the PIN that only a strong biometric can read (`BiometricSecret`).
  * On iOS it is a keychain item (`.biometryCurrentSet`).
  * On Android 11 and newer, `BiometricSecretStore.kt` keeps it under an RSA-OAEP Android Keystore key that needs a class 3 biometric for every use and is invalidated by a new enrollment. Values are encrypted with the public key, without a prompt, and decrypted only after BiometricPrompt.
  * Older Android versions store nothing, and the PIN is typed.
  * A first Android build without any native side closed at first launch (`MissingPluginException` on `cupcake.biometric_secret`). Dart now treats a missing implementation as "nothing stored".
  * Not yet checked on a device or emulator. Test the flow with an enrolled fingerprint (`adb -e emu finger touch 1` on an emulator): enable, unlock, cancel, and a new enrollment, which must drop the copy.

## Flags

| Define | Effect |
|---|---|
| `CAKE_ANDROID_MULTISIG=true` | Shows Multisig on Android in both apps: the switcher and groups in Cake Wallet's Wallets tab, the Multisig entry and the network switch in Cupcake. In Cupcake it also adds `INTERNET` to a release build (`android/app/src/multisig/AndroidManifest.xml`). |
| `CAKE_NEARBY_TRANSPORT=ble\|lan\|multipeer` | Selects the Nearby transport ([Bluetooth LE](../../packages/cake_nearby/docs/bluetooth.md), [migration notes](../../packages/cake_nearby/docs/transport-migration.md)). Unset keeps the defaults: local network on Android, Multipeer on iOS. |
| `CAKE_NEARBY_LAN=true` | iOS only, older switch: use the local network transport so that an iPhone can pair with an Android phone. |
| `hasDevOptions=true` | Developer options, including Multisig on stagenet. On by default in debug and profile builds. |

## Permissions

Cake Wallet's base manifest already declares `INTERNET`, `CAMERA`, the Bluetooth permissions for hardware wallets (`BLUETOOTH_SCAN` with `neverForLocation`, `BLUETOOTH_CONNECT`, `BLUETOOTH_ADVERTISE`) and the notification and foreground service permissions. The plugins add:

| Plugin | Permissions |
|---|---|
| `cake_nearby` | `ACCESS_NETWORK_STATE`, `VIBRATE`, `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_ADVERTISE`, `BLUETOOTH_CONNECT`; feature `bluetooth_le`, not required |
| `guardian_transfer` | `USE_BIOMETRIC` |
| `local_auth_android` | `USE_BIOMETRIC` |
| `cake_multisig` | none |

Cupcake declares only `VIBRATE` and `USE_BIOMETRIC` and receives the plugin permissions above. A Cupcake release build has no `INTERNET` permission unless it is built with `CAKE_ANDROID_MULTISIG=true`, so the local network transport of Nearby cannot work there. The Bluetooth LE transport needs no network permission. Debug builds always have `INTERNET` from Flutter.

Cupcake handles `cupcake-guardian://import/…` links with a `VIEW` intent filter on `MainActivity` and the `cupcake.guardian.links` channel, like the URL type on iOS. Flutter's own deep linking is turned off, as on iOS. Cake Wallet's "Open in Cupcake" starts that link.

## What an emulator can check

An Android emulator has no hardware-backed keystore, no usable Bluetooth and no physical vibration.

* The SDK test app runs threshold recovery, the Nearby pairing in memory and a 2-of-2 Multisig group through the Rust library.
* Two emulators on one host discover each other over the local network transport. The test on an 8 GB host was unreliable, so pairing was not concluded.
* In the test app, the Nearby screens, their phases, back button behaviour, system bars and haptic patterns were compared with iOS. See [cake_nearby on Android](../../packages/cake_nearby/docs/android.md).
* Multisig stops at "keystore unavailable": `KeyStoreBridge` refuses keys that are not hardware-backed. `guardian_transfer` is designed to report itself unavailable there for the same reason, which hides Cupcake custody and Guardian Nearby. This is expected. Do not add a software fallback.
* Opening and exporting Guardians in Cake Wallet needs only Cake's own authentication, with or without a screen lock (checked on the emulator without one). Cupcake's Multisig authorization and sending a Guardian to Cupcake still ask for the device owner and need a screen lock. Without one, Cupcake says "Could not complete this action. Check your device passcode and try again". Set a lock with `adb shell locksettings set-pin 1234` on a disposable emulator.
* Guardian `.cake` import uses the system document picker through `GuardianFileImport.java`, the Android side of the `import` call that iOS answers in AppDelegate. It allows at most 255 files of at most 1600 bytes, checks names and declared sizes before reading, and reads with a bound. Nothing is copied into the app's cache. Checked on the emulator: one valid share, three shares in one multi-selection, an oversized `.cake` and a `.txt` (both refused), and cancel.
* A Cupcake link can be sent with `adb shell am start -a android.intent.action.VIEW -d "cupcake-guardian://import/…"`. The emulator drops it after reading it because custody is unavailable there.

## Physical-device checklist

Use Android 12 or newer, and Android 15 for the locked-device checks. Record the model, Android version and security patch level.

* **Keystore and StrongBox.** Multisig creates its wrapping key in hardware. Run eight concurrent unlocks, then wipe, create and verify. Kill the app during `create` and check that the next start recovers. Guardian custody keys land in StrongBox where present and in the TEE otherwise. Check key agreement inside and outside the 600 s session. On Android 15, vault and keys are refused while the device is locked. Removing the screen lock invalidates the keys.
* **BiometricPrompt.** Check sending a Guardian to Cupcake from Cake Wallet (the five-minute session, ended on pause and on duress), custody in Cupcake, and Cupcake's Multisig authorization with a strong biometric, with the device credential, with Cancel, and on a phone without a screen lock (the message appears and nothing opens). Guardian access and export in Cake Wallet ask only for Cake's PIN or Cake's biometrics.
* **Bluetooth LE between phones.** Build both apps with `CAKE_NEARBY_TRANSPORT=ble`. Check the permission prompts, discovery, the five symbols on both screens, mismatch, cancel on either side and reconnection. Measure throughput and setup time, and a Multisig group large enough to rotate links. Follow the [Bluetooth test plan](../../packages/cake_nearby/docs/bluetooth.md).
* **iPhone and Android.** Hand a Guardian share over by file and by QR in both directions. Hand off custody between an iPhone and an Android phone with the same transport on both. Open a `cupcake-guardian` link from Cake Wallet into Cupcake, with Cupcake running and closed, and with the Cupcake lock screen showing.
* **Duress PIN.** On a throwaway wallet, the duress PIN removes the wallets, the Guardian archive, the custody vault and its keys, and the Multisig groups and keystore entry.

Record the revision, devices and outcome. Leave secrets, device identifiers, wallet labels and private logs out of reports.
