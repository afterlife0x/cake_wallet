# The nearby experience on Android

`NearbyExperience` is Flutter code. iOS and Android run the same widgets, painters, timings and session, so most of the experience is identical by construction. This page lists what that covers, the Android-only adjustments and why each one leaves iOS unchanged, how the haptic patterns map to Android, and what an emulator cannot check.

## Identical by construction

- **Choreography.** The particle cloud, the mark forming, the hop while waiting for the touch, the wave on touch, the symbols springing in, the mark dissolving through the top edge and the other app's mark falling in all come from `lib/src/ui/nearby_painter.dart` and `nearby_experience.dart`. They are driven by one ticker and the constants in `NearbyMotion`, in seconds, so they keep the same timing and easing at any frame rate.
- **Proportions.** Sizes derive from the screen in logical pixels: the mark is 30 % of the shorter side, centred at 36 % of the height (26 % while the symbols show), with up to 46 px symbols. A 1080 x 2340 phone at 2.75x is 392.7 x 850.9 dp. An iPhone 15 Pro is 393 x 852 pt, so the layout matches to within a pixel.
- **Symbols.** `symbols.dart` draws the 64 symbols as vector paths. No platform font or icon set is involved.
- **Typography and colours.** They come from the host app's theme and `NearbyBrand`. An app that bundles its font, such as Cupcake with Lato or Cake Wallet with Wix Madefor Text, renders the same text on both platforms.
- **Touch gesture.** `CakeNearbyPlugin.java` uses the same threshold (1.25 g) and debounce (0.8 s) as `NearbyLink.swift`.

## Android-only adjustments

Each change below applies only on Android, or is a no-op on iOS by arithmetic. `test/nearby_experience_platform_test.dart` checks both platforms.

| What Android showed | Cause | Change | iOS |
|---|---|---|---|
| A one-pixel bright line across the screen at about mid-height while the edge light is on | The light's band is `radius + 320` logical pixels tall (367 at 2.75x, which is 1009.25 device pixels). The fade mask (`ShaderMask`, `dstIn`) covers only part of the last pixel row, so that row of the blurred side glow stays bright. | The band height is rounded down to a whole number of device pixels. | At 2x and 3x the height is already whole (375, 367, 338 pt). The test checks the heights are unchanged. |
| A light grey bar behind three-button navigation, and dark icons on the dark screen | Since Android 15 apps draw edge to edge and the system adds a contrast scrim. The icon colours come from the host app. | While the experience is open, an `AnnotatedRegion` asks for light status and navigation icons and no navigation scrim. On leaving, the scrim returns along with icons matching the host theme's brightness. App bars restyle only the status bar, so the navigation bar must be reset explicitly. | No region is added on iOS. The status bar style there is untouched. |
| The edge light's corners used iPhone radii (55, 47 or 18) chosen from the status bar height | The status bar height says nothing about an Android display's corners. | The plugin reports the display's corner radius (`cornerRadius`, `Display.getRoundedCorner`, API 31+). Square or unknown displays get the 18 dp curve the iPhone SE uses. | The iPhone heuristic is unchanged. |
| The back button closed the screen without `onFinished`, so a completed exchange returned `null` to the caller | Android has a system back action. iPhone has none on this screen. | `PopScope` makes back do what the close button does: `onFinished(true)` after success, cancel otherwise. | No `PopScope` on iOS. |
| A sparkle splash when tapping a button | Material 3 uses `InkSparkle` only on Android. | The buttons use `InkRipple`, as iOS does, unless the app set another splash. | `null` on iOS, so the theme applies as before. |
| Every haptic was one flat buzz of 12, 40 or 70 ms | `pulse()` used a single `createOneShot`. | `NearbyHapticPatterns` renders each Core Haptics pattern (below). | Swift is not changed. |

## Haptics: iOS to Android

`NearbyHaptics.play(name)` sends the same names on both platforms: `pulse`, `approach`, `connect`, `tick`, `success`, `error`. `android/.../NearbyHapticPatterns.java` holds the same events as `NearbyHaptics.pattern(_:)` in `NearbyLink.swift`. A unit test parses the Swift file and the Dart names and compares them value for value.

The plugin plays the first form the vibrator supports:

1. A `VibrationEffect.Composition` (API 30+), when the vibrator supports every primitive. Patterns with more than one primitive also need API 31 for `getPrimitiveDurations`. Android counts each delay from the end of the previous primitive, so the reported durations place every primitive at its iOS start time.
2. A waveform with amplitudes (`createWaveform(timings, amplitudes, -1)`, API 26+, when `hasAmplitudeControl()`). Amplitude is intensity × 255. A transient lasts 12 ms when crisp and up to 28 ms when dull (`30 - 20 × sharpness`). A continuous event rises over its attack and falls over its decay in 20 ms steps. Overlapping events take the stronger value.
3. On/off pulses at the same times (`createWaveform(timings, -1)`, or `vibrate(long[], -1)` below API 26): one pulse per transient, and one 30 ms pulse where a continuous event is strongest.

| Name | iOS Core Haptics (time s, intensity, sharpness) | Android composition | Android waveform (ms → amplitude) |
|---|---|---|---|
| `pulse`, the heartbeat at each hop | transient 0, 0.42, 0.08; transient 0.24, 0.24, 0.05 | `LOW_TICK` 0.42 at 0, `LOW_TICK` 0.24 at 240 ms (API 31) | 28 ms → 107, silence, at 240 ms 29 ms → 61 |
| `approach`, phone found | continuous 0.45 s, 0.45, 0.25, attack 0.4, decay 0.05 | `SLOW_RISE` 0.45 | rises from 3 to 112 over 400 ms, falls to 1 by 450 ms |
| `connect`, phones touched | transient 0, 1.0, 0.75; continuous 0.02 + 0.38 s, 0.55, 0.12, decay 0.36 | none: no primitive fades over 380 ms | 15 ms → 255, at 20 ms 136 falling in 20 ms steps to 0 at 380 ms |
| `tick`, each symbol | transient 0, 0.55, 0.6 | `CLICK` 0.55 | 18 ms → 140 |
| `success` | transient 0, 0.6, 0.45; transient 0.14, 1.0, 0.7; continuous 0.16 + 0.3 s, 0.3, 0.1, decay 0.28 | none: it ends with a 300 ms fade | 21 ms → 153, at 140 ms 16 ms → 255, at 160 ms 74 falling to 0 by 460 ms |
| `error` | transient 0, 0.1 and 0.2 s, each 0.85, 0.9 | `CLICK` 0.85 three times, 100 ms apart | 12 ms → 217 at 0, 100 and 200 ms |

Devices without Core Haptics fall back to UIKit feedback generators on iOS. On Android the fallbacks are the waveform and on/off rows above.

## What was checked on an emulator

AVD `CakePreview35` (AOSP ARM64, API 35, 1080 x 2340, 2.75x), debug build of the preview harness. The harness's Nearby UI tour runs a real `NearbySession` and pairing against a second session in the same process, over an in-memory transport pair. It reaches every phase: searching, phone found, connect without touching, the five symbols, waiting for the other phone, working, success, symbols that differ, cancelled by the other phone, and other phone disconnected.

- The screenshots before and after the changes were compared with the iOS screenshots of Cupcake (iPhone 15 Pro) and Cake Wallet (iPhone SE), and with the iOS recording `docs/community/nearby.gif`.
- The mid-height line was measured in every capture: one row of pixels at y = 1009 before the change, none after.
- The emulator's example vibrator HAL records what it plays (`adb shell dumpsys vibrator_manager`). After the change it shows the primitives and waveforms above, with the second `LOW_TICK` delayed so it starts at 240 ms.
- Three-button and gesture navigation were both checked.

## Emulator limits

- **No vibration.** The HAL only records effects. How strong each pattern feels on an actuator still needs a phone.
- **No real touch.** The tour reports the touch to both sessions in memory. The accelerometer threshold was not exercised.
- **Square corners.** The emulator reports no rounded corner (`cornerRadius` = 0), so only the 18 dp fallback was seen. A phone with rounded corners should show its own radius.
- **Frame pacing.** The emulator renders in software and the build was debug, so smoothness and jank were not measured. Timing does not depend on frame rate.
- **One device.** Radio discovery, Android to iPhone, needs two phones (see [transport-migration.md](transport-migration.md)).
