# iOS transport migration: Multipeer Connectivity to Network framework

Apple deprecated Multipeer Connectivity in iOS 27.0. The iOS 27.3 SDK marks the framework `API_DEPRECATED("Use Network Framework instead", ios(7.0, 27.0))`, and Apple's [TN3213](https://developer.apple.com/documentation/technotes/tn3213-moving-from-multipeer-connectivity-to-network-framework) describes the move. The framework still works on current releases. This adapter keeps it as the iOS default until the replacement passes the device checks below, then removes it.

Pairing, the five-symbol comparison, encryption and message ordering come from [Nearby Protocol](https://github.com/afterlife0x/nearby_protocol). They do not depend on the transport. Only the iOS link layer changes.

## Transports

| Source | Framework | Role | Status |
|---|---|---|---|
| `ios/Classes/NearbyLink.swift` | Multipeer Connectivity | Two-device link | iOS default, deprecated |
| `ios/Classes/NearbyHub.swift` | Multipeer Connectivity | Coordinator for up to 15 links | iOS default, deprecated |
| `ios/Classes/NearbyLan.swift` | Network framework (Bonjour, TCP, ephemeral port) | Link and coordinator (`hub` flag) | iOS opt-in |
| `android/.../LanSession.java`, `FramedSocket.java` | Network Service Discovery, TCP | Link | Android default |
| `ios/Classes/NearbyBle.swift`, `android/.../Ble*.java` | Core Bluetooth, Android Bluetooth LE GATT | Link and coordinator (`hub` flag) | Opt-in on both, not tested on phones |

`NearbyLan` and the Android transport share one wire format, so an iPhone and an Android phone on the same network can reach each other:

- Bonjour / NSD service type `_cake-link-v1._tcp`.
- Each frame is a 4-byte big-endian length followed by 1 to 8192 bytes. The limit matches `NearbyLink.maxMessage` on iOS and `FramedSocket.LIMIT` on Android.
- TCP keepalive on every link: 5 seconds idle, a probe every 2 seconds, 3 failed probes. A peer that leaves without closing the connection (out of range, Wi-Fi drop, power off) is reported as disconnected in about 11 seconds instead of at the session's two-minute deadline. Multipeer detects this on its own; the TCP transports need the probes.

Both apps declare `_cake-link-v1._tcp` in `NSBonjourServices` and explain local network access in `NSLocalNetworkUsageDescription`. In Cake Wallet the keys live in `ios/Runner/InfoBase.plist`, which `scripts/ios/app_config.sh` copies to `Info.plist`. iOS blocks Bonjour browsing for a service type that is not declared there.

## Select the transport

`lib/src/radio.dart` decides at build time. Without `CAKE_NEARBY_TRANSPORT` the defaults are unchanged: `useNearbyLan` is true only for an iOS build made with `--dart-define=CAKE_NEARBY_LAN=true`, which talks to `NearbyLan` over the `cake.nearby.lan` channel; every other iOS build uses Multipeer over `cake.nearby`; Android uses the LAN transport over `cake.nearby`. `--dart-define=CAKE_NEARBY_TRANSPORT=ble|lan|multipeer` overrides this on both platforms (`multipeer` means LAN on Android). `ble` selects the Bluetooth transport over `cake.nearby.ble` and `cake.nearby.ble.hub`.

## What has been checked

- All four Swift classes typecheck against the iOS 27.3 SDK with an iOS 15 deployment target (exit code 0, no errors). With an iOS 27 target, the compiler reports the Multipeer deprecations in `NearbyLink.swift` and `NearbyHub.swift` only. `NearbyLan.swift` does not import Multipeer Connectivity.
- `FramedSocketTest` passes 4 of 4 on the JVM: split headers and coalesced frames, invalid lengths and a partial end of stream, overlapping writes staying in order, and close unblocking a pending read while queued sends complete.
- On an Android 15 ARM64 emulator, the example app sent 50 messages over local NSD and received them in order.
- Two Android emulators on shared virtual Wi-Fi discovered each other over NSD and connected. The keepalive change compiles on both platforms (Swift typecheck, Android Gradle build).

## Not checked yet

- `NearbyLan` between two physical iPhones: discovery, the touch gesture, the comparison, transfer, cancellation and reconnection.
- iPhone to Android with real radios and the shared wire format. No physical Android device is available.
- The local network permission prompt on a device, including denial and a later grant from Settings.
- Background and foreground transitions while a link is open.
- Detection of a peer that disappears, with keepalive, measured on two devices.

## Bluetooth LE as the single transport

The Bluetooth transport ([bluetooth.md](bluetooth.md)) could replace both Multipeer and `NearbyLan`, on both platforms:

- It is the only option that works the same on iOS and Android without a shared network: no Wi-Fi, no hotspot, no router that isolates clients, no local network permission, and no `INTERNET` permission on Android, which matters for Cupcake.
- It does not depend on Multipeer, so the iOS 27 deprecation stops mattering, and an iPhone and an Android phone pair directly.
- It has one wire format and one scheduler, written twice (Java and Swift) and checked byte for byte against each other.

What it costs: throughput is far lower than TCP (an assumed 3 to 8.5 KB/s per link), it needs Android 12 or later, and a hub can keep only a few connections at once, so groups larger than 7 participants rotate. Before it can become the default:

1. Pass the physical test plan in [bluetooth.md](bluetooth.md#physical-test-plan) on iPhone SE (3rd generation), iPhone 15 and at least one Android 12+ phone, in every pairing direction.
2. Measure connection set-up time, MTU and throughput, and recompute the ceremony estimates with the measured values. A 16-participant multisig ceremony must fit the 10-minute group session with margin, and the finish phase the 60-second wait; if not, add L2CAP channels under the same records first.
3. Check the advertisement with a scanner (one random UUID, nothing else, nothing outside a session), the permission prompts and their denial, and Bluetooth turned off mid-session.
4. Exercise rotation (a test build with a budget of 2 is enough) and the limit shrink with a watch or earbuds connected.
5. Decide what happens on Android 11 and older, which the Bluetooth transport does not support: keep the LAN transport there, or raise the minimum.
6. Switch every build at once, for the same reason as below: a Bluetooth build cannot find a Multipeer or LAN build. Keep the old transports behind the define for one release, then remove them.

## Plan

Switch every iOS build at once. Do not choose the transport by iOS version: Multipeer and the LAN transport cannot discover each other, so an iPhone on iOS 26 and one on iOS 27 would stop pairing. `NearbyLan` typechecks with the iOS 15 deployment target, so it runs on every iOS version the app supports. A build that uses the earlier `cake-nearby/1/*` pairing domains cannot pair with one using `nearby-protocol/1/*` either, so the transport switch can ship in the same release without adding a new break.

1. Run the `CAKE_NEARBY_LAN` build on two iPhones through the checks above.
2. Repeat between an iPhone and an Android phone.
3. Make the LAN transport the iOS default and keep Multipeer behind a flag for one release.
4. Remove `NearbyLink.swift`, `NearbyHub.swift`, the Multipeer import and the `_cake-nearby._tcp` / `_cake-nearby._udp` Bonjour entries once the LAN transport has shipped.
