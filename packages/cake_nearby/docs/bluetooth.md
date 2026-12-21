# Bluetooth LE transport

A third native transport for Nearby, next to Multipeer (iOS) and the local network (iOS opt-in, Android). It runs over Bluetooth LE GATT on both platforms, so an iPhone and an Android phone can pair without sharing a Wi-Fi network, and an offline signer such as Cupcake needs no network permission at all.

Status: the code compiles on both platforms and the platform-independent logic is tested (see [Test evidence](#test-evidence)). **Nothing in this document has run on a phone yet.** Every timing figure below comes from a model, not from a measurement.

Pairing (X25519, commitments, the five-symbol comparison, AES-256-GCM) runs above the transport and is unchanged. The transport carries opaque frames of 1 to 8192 bytes, in order, exactly once, and reports one `disconnected` per dead link, which is the same contract as the other transports.

## Select it

Build with `--dart-define=CAKE_NEARBY_TRANSPORT=ble`. Accepted values are `ble`, `lan` and `multipeer` (`multipeer` means `lan` on Android, which has no Multipeer). Without the define nothing changes: iOS uses Multipeer unless built with `CAKE_NEARBY_LAN=true`, Android uses the local network. The rule is `resolveNearbyTransport` in `lib/src/radio.dart`.

| Channel | iOS | Android |
|---|---|---|
| `cake.nearby.ble` | `NearbyBle` (hub off) | `BleDriver` (hub off) |
| `cake.nearby.ble.hub` | `NearbyBle` (hub on) | `BleDriver` (hub on) |

The methods and events are those of the local network channels (`start`, `stop`, `send`, `seek`, `close`; `connected`, `disconnected`, `message`, `bump`, `failed`), plus two additions that existing code ignores:

- `failed` carries an error code: the string itself on the single channel, `{"link": -1, "code": ...}` on the hub channel.
- `rssi` carries a signal strength reading (see [Signal strength](#signal-strength-telemetry-only)).

Both platforms must use the same transport: a Bluetooth build cannot find a local network build.

## Source

| File | Contents |
|---|---|
| `android/.../BleFraming.java`, `ios/Classes/NearbyBleCore.swift` (`BleFraming`) | Records, chunk decoder, derived characteristic UUIDs |
| `android/.../BleLink.java`, `NearbyBleCore.swift` (`BleLink`) | One virtual link: sequence numbers, acknowledgements, resend after reconnection |
| `android/.../BleGate.java`, `NearbyBleCore.swift` (`BleGate`) | The door: who gets the waiting side's only slot |
| `android/.../BleRotation.java`, `NearbyBleCore.swift` (`BleRotation`) | The hub's connection scheduler |
| `android/.../BleSession.java`, `BleCentral.java`, `BlePeripheral.java`, `BleDriver.java` | Android radio code and method channel |
| `ios/Classes/NearbyBle.swift` | iOS radio code (`BleCentralEngine`, `BlePeripheralEngine`) and method channel |
| `lib/src/radio.dart` | Transport selection, channel names, `NearbyTelemetry` |

The four pure-logic parts exist twice, in Java and in Swift, and are checked against each other byte for byte.

## Roles

| Nearby role | GATT role | Radio activity |
|---|---|---|
| Responder (`advertise`), hub member | Peripheral (GATT server) | Advertises while it waits, never scans |
| Initiator (`discover`) | Central (GATT client) | Scans, never advertises |
| Hub | Central, up to 15 links | Scans, never advertises |

The side that finds is the central for two reasons. iOS gives a peripheral no way to disconnect a central, and the hub must be able to close individual links and rotate them. It also matches the local network transport, where the discovering side opens the connection.

## Advertising and discovery

Adapted from Foxy (getfoxy/iOS, MIT): unlinkable advertising with a fresh service UUID and recognition by shape.

- Each peripheral session picks a fresh random 128-bit service UUID (version 4). The advertisement carries that UUID and nothing else: no local name, no manufacturer data, no service data, no TX power. Two sessions of the same phone cannot be linked by their advertisements.
- The characteristic UUIDs are derived from the service UUID, so a scanner that has never seen the session can still confirm it: `uuid(label, service) = first 16 bytes of SHA-256(UTF-8 label ‖ 16 service UUID bytes)`, with labels `nearby-link/1 inbox` and `nearby-link/1 outbox`. The result is used as-is, without setting version bits.
- The central scans without a filter (there is no fixed UUID to filter on) and keeps advertisements with the Nearby shape: connectable, exactly one 128-bit service UUID that is not on the Bluetooth base UUID, no manufacturer data, no service data. It connects, discovers the service, and checks that both derived characteristics exist with the right properties. Anything else is disconnected and remembered for the session, so it is not tried again.
- Unfiltered scanning only runs while the app is in the foreground. Both platforms stop scanning when the app goes to the background and resume when it returns.

Golden vector (identical in Java, Swift and Python `hashlib`): service `0f1e2d3c-4b5a-6978-8796-a5b4c3d2e1f0` gives inbox `7939891b-ff56-f16f-ebb5-5f378b491101` and outbox `6d12b5b3-c4bd-71fb-d968-e9c695f7bb2b`.

Adapted from Foxy (getfoxy/iOS, MIT): the silent finder. Only the waiting side advertises, and only while it waits:

- The responder advertises from `start` until a central sends a valid HELLO (see [The door](#the-door-who-gets-the-slot)). Centrals that connect without one do not stop it. Once a link is admitted, a two-device responder never advertises again in that session: the transport cannot see the code comparison, so a link that fails ends the session, and a retry starts a new session with a new UUID. A hub member advertises again only while its hub is away, and then admits only that hub.
- The initiator and the hub only listen. They emit nothing until they connect to a phone that has the Nearby shape.
- Nothing advertises or scans outside an active Nearby screen. Core Bluetooth managers and the Android GATT server exist only between `start` and `stop`; on iOS that also means the Bluetooth permission prompt appears when a Nearby screen starts, never at launch.

## GATT layout

One primary service (the session UUID) with two characteristics. Neither requires encryption or authentication, so no operating system pairing prompt ever appears, and no error the peripheral returns is an authentication or encryption error (those make the other phone offer to pair).

| Characteristic | Properties | Direction |
|---|---|---|
| Inbox | Write (with response) | Central to peripheral |
| Outbox | Indicate, with its CCCD | Peripheral to central |

### Why write with response and indications

- **Write with response** (central to peripheral). Each write is confirmed at the ATT layer, and the confirmation is the flow control: the central sends the next chunk only after the previous one is acknowledged, so there is exactly one write outstanding per link. Writes without response would need a second, application-level window, and iOS (`canSendWriteWithoutResponse`) and Android (`onCharacteristicWrite` per packet, with known drops on some stacks) differ in how they signal room. The Android peripheral answers a write only after it has processed the chunk; the iOS peripheral answers after `didReceiveWrite` has processed it.
- **Indications** (peripheral to central), for the same reason in the other direction: each indication is confirmed by the central's stack before the next one is sent. Android sends one at a time (`onNotificationSent`). On iOS `updateValue` queues indications and returns false when the queue is full; the same chunk is offered again in `peripheralManagerIsReady`. Notifications would be faster but can be dropped silently when a queue overflows, and the transport would then need its own retransmission inside a connection.
- **Throughput cost.** One chunk per direction per round trip, which is about one chunk per two connection intervals. With a 15 to 30 ms interval and a 182 to 512 byte chunk that is roughly 3 to 8.5 KB/s per link. This is an assumption, not a measurement.
- **No L2CAP channels now.** L2CAP connection-oriented channels would give stream semantics and several times the throughput, but they need a PSM exchange over GATT first, behave differently across Android vendors, and add another path to test. The record layer below is already a stream, so L2CAP can be added later under the same records without changing anything above.

### MTU and chunk size

- Android centrals request an ATT MTU of 517, then a high connection priority. iOS negotiates the MTU on its own (usually 185 on older phones, up to 527).
- A chunk is at most ATT MTU − 3 bytes, clamped to 20..512. The iOS central uses `maximumWriteValueLength(for: .withoutResponse)` even though it writes with response, because the with-response value allows long (prepared) writes, which the transport never uses: every chunk is one ATT write. The iOS peripheral uses `central.maximumUpdateValueLength`.
- The peripheral rejects prepared writes and writes with an offset.

## Records

Both directions carry a byte stream of records, cut into chunks anywhere. A record is a 4-byte big-endian header (record type in the top byte, body length in the low 24 bits) followed by the body.

| Type | Value | Body | Length |
|---|---|---|---|
| DATA | 0 | sequence number (u32) + frame (1..8192 bytes) | 5..8196 |
| HELLO | 1 | version 1, flags (bit 0: resumable), token (16 bytes), next (u32) | 22 |
| WELCOME | 2 | version 1, next (u32) | 5 |
| ACK | 3 | next (u32) | 4 |
| CLOSE | 4 | empty | 0 |
| REJECT | 5 | reason: 1 busy, 2 version, 3 malformed | 1 |

- A frame's 4-byte length prefix is the record header, so a frame larger than a chunk simply continues in the next chunks. The receiver accepts any split and any coalescing; the sender packs consecutive records into each chunk (HELLO travels alone until WELCOME arrives).
- A header with an unknown type, a wrong fixed length, or a DATA length outside 5..8196 is rejected as soon as its 4 bytes have arrived, before any of its body is buffered.
- Only the central sends HELLO; only the peripheral sends WELCOME and REJECT.

## Virtual links and resending

Adapted from Foxy (getfoxy/iOS, MIT): resend from a sequence number after reconnection.

A Nearby link is a `BleLink`, which can outlive several physical connections:

- Every frame gets a sequence number and stays stored until the other side acknowledges it. ACK carries the next sequence number the receiver expects; it is sent after frames arrive (coalesced with outgoing data when possible).
- On every connection the central sends HELLO with its token and the next sequence number it expects; the peripheral answers WELCOME with the next number it expects. Each side then resends from the other's `next`, byte for byte (the same records, re-cut for the new MTU). Frames below `next` are dropped from the store; frames already received are recognised by their sequence number and not delivered twice. A lost acknowledgement therefore never produces a duplicate.
- The store is bounded per link: 128 frames or 512 KiB, whichever comes first. A `send` that would exceed it fails with a `send` error instead of growing memory. Nearby features send one message and wait for an answer, far below the bound (multisig envelopes are split in parts of 3000 bytes; the largest Dart message is 6144 bytes).
- The token is 16 random bytes chosen by the central for the link. The peripheral binds to the first HELLO it admits (whose `next` must be 0) and afterwards accepts only the same token, and only if the link was marked resumable.
- Hub links are resumable. A two-device link is not: if its connection drops, the link is dead and both sides report `disconnected`.

## The door: who gets the slot

Adapted from Foxy (getfoxy/iOS, MIT): the first valid frame wins the slot, not the first connection.

The waiting side has one slot. Connecting or subscribing reserves nothing:

- A central that subscribes, or writes, starts a 3-second timer. Its first record must be a complete, valid HELLO within those 3 seconds, sent only after subscribing, with nothing after it in the same chunk. A central that sends anything else, or nothing in time, is turned away: it receives REJECT if it listens, and on Android its connection is cancelled after 200 ms. iOS cannot disconnect a central, so there the turned-away central's writes are refused until it leaves; our own central disconnects on REJECT.
- At most 8 centrals wait at the door at once. Further ones are turned away until a place frees.
- The first valid HELLO binds the slot, advertising stops, and `connected` is reported. Later centrals are turned away with REJECT busy.
- While centrals are turned away, advertising continues (it restarts after every connection change). A hub member's link that drops keeps its binding: the member advertises again and admits only its hub's token.
- On Android the GATT server sees every LE connection the phone has (a watch, earbuds). The timer starts only when a central touches the Nearby service, and the bound device's own connection is never cancelled.

## Hub and rotation

Phones keep only a few BLE connections at once: iOS and many Android radios accept around 7 to 10 in practice, fewer while also scanning, and a peripheral phone may already be connected to a watch. The hub therefore keeps at most a **budget of 6** physical connections and rotates the members when a group is larger. Dart still sees one continuous link per member, and the 16-participant limit (hub plus 15) does not change.

- A group of up to 6 members behaves like a set of plain persistent connections: nothing rotates.
- With more members, `BleRotation` decides every 250 ms who is connected. Priorities, highest first: a closed link that still has data to deliver; the member being sought or just linked (pinned until the next seek, so the touch and code comparison are never interrupted); members with pending data or not visited for 20 s; members whose poll is due. A visit lasts until nothing is pending for 0.8 s, or 8 s while others wait. A member with nothing to exchange is polled after 2 s, then 4, 8 and at most 10 s.
- A connection is never ended in the middle of a record if it can be avoided; if it is, the resend rule makes it harmless.
- If a connection attempt fails at once while several links are up (iOS `CBError.connectionLimitReached`; on Android status 133 or 257 within 1 s with at least 3 links up), the budget shrinks to the number of links up, but never below 2.
- An attempt that has not completed in 8 s is cancelled and retried.

### Liveness

- The hub reports a member `disconnected` once, after 20 s in which it wanted that member but could not reach it (the member not advertising, or every attempt failing). Time spent waiting for its turn does not count, so a waiting member is never reported.
- A member reports `disconnected` once if its hub has been away for 45 s. The model's longest gap between two visits of the same member under heavy load is 23.2 s, below 45 s with margin.
- A two-device link reports `disconnected` as soon as the platform reports the connection lost (supervision timeout, usually 4 to 6 s, or the other side closing).
- `failed` (with a code) is sent once if Bluetooth turns off or the session cannot continue; every open link then ends.

### Timing estimates for 16 participants (unmeasured)

From the scheduler model in `BleRotationTest` and the Swift twin (identical figures to the millisecond), for 15 members with a connection set-up of 1 to 2.5 s and 1.5 to 8.5 KB/s per link. These are estimates, not measurements.

| Phase | Data per member | Estimate |
|---|---|---|
| Idle cycle (everyone visited once) | none | 10.0 to 12.2 s |
| Finish (each member receives about 300 bytes) | 300 B down | 4.1 to 9.7 s |
| Roster (setup and member keys) | 40 KB down, 300 B up | 19.4 to 108.7 s |
| One relay round | 30 KB each way | 25.1 to 154.9 s |
| Longest gap between visits under load | 100 KB each way | 23.2 s |

The multisig ceremony waits up to 60 s for the finish messages (`monero_multisig` `ceremony.dart`, `relay.dart`) inside a 10-minute group session (`cake_multisig` `nearby.dart`). The finish phase fits well inside 60 s in every case of the model, and no member is reported unreachable while it waits for its turn. The whole ceremony is the risk: pairing 15 members one by one takes roughly 5 to 7.5 minutes of human time, and at the slow end of the model the data phases add several more minutes, which can come close to or exceed the 10-minute session for a 16-participant group. Groups within the budget (up to 7 participants) are not affected by rotation. L2CAP channels are the planned answer if measurements confirm the slow end.

## Errors

`start` fails, and a running session sends `failed`, with one of these codes. `NearbyTelemetry.lastFailure` keeps the last one, so a host can show a specific message next to the generic Nearby failure; the session itself treats them like any other start failure or loss of the link.

| Code | Meaning |
|---|---|
| `bluetooth-unsupported` | No BLE, or Android before 12 |
| `bluetooth-permission` | The Bluetooth (iOS) or Nearby devices (Android) permission was denied |
| `bluetooth-off` | Bluetooth is turned off, or turned off during the session |
| `bluetooth-unavailable` | Advertising or the GATT service could not start, or the stack reset |

A `start` that is interrupted by `stop` fails with `cancelled`. `stop` lets stored messages go out for a bounded time (3 s on the waiting side, 30 s for a closed hub link) and then releases everything; the next `start` ends a session that is still finishing.

## Permissions

- **Android 12 (API 31) or later.** The plugin manifest declares `BLUETOOTH_SCAN` with `usesPermissionFlags="neverForLocation"`, `BLUETOOTH_ADVERTISE` and `BLUETOOTH_CONNECT`, which together are the runtime "Nearby devices" permission. `BleDriver` asks for them when a Bluetooth Nearby screen starts. No location permission is needed or requested. Before Android 12, scanning would need location permission and location services turned on; the transport reports `bluetooth-unsupported` there instead, so the plugin does not declare the legacy `BLUETOOTH` and `BLUETOOTH_ADMIN` permissions. Cake Wallet already declares all of these for hardware wallets, with the same values, so its merged manifest does not change.
- `uses-feature android.hardware.bluetooth_le` with `required="false"`, so phones without BLE can still install the app.
- No `INTERNET` permission anywhere. Cupcake stays without network permission.
- **iOS**: `NSBluetoothAlwaysUsageDescription` in Cake Wallet (`ios/Runner/InfoBase.plist`, now mentioning both hardware wallets and nearby phones) and in Cupcake (`ios/Runner/Info.plist`). No background modes: Nearby is a foreground interaction.

## Privacy

- The advertisement contains one random service UUID that changes every session, and nothing else. No device name, no stable identifier, no manufacturer data.
- The platforms use random, rotating Bluetooth addresses for advertising.
- Advertising and scanning happen only during an active Nearby session, stop on cancel and finish, and unfiltered scanning stops in the background.
- A phone that connects to the GATT server can read the Generic Access device name, which is a platform property this transport cannot hide. On iOS 16 and later it is the device model rather than the user's name; this still has to be checked on hardware.

## Security

There is no Bluetooth pairing and no link-layer encryption: anyone nearby with a sniffer can see every byte, including tokens and sequence numbers. That is deliberate. The pairing above the transport gives the end-to-end key agreement, the five-symbol comparison that defeats a man in the middle, and AES-256-GCM on every message. What an attacker can do at this layer:

- Take the slot first with a valid HELLO: the users see no touch or a mismatching code, and retry. Same as on the local network.
- Replay a sniffed token while a hub is away and inject or acknowledge frames: injected frames fail authentication, and acknowledged-but-lost frames make the session time out. Denial of service only; the token is for routing, not authentication.
- Keep connecting: the door limits each central to 3 seconds and 8 at a time.

## Signal strength (telemetry only)

Adapted from Foxy (getfoxy/iOS, MIT): advertisement and connection readings kept as separate scales.

The central reports readings as `rssi` events, which Dart exposes as `NearbyTelemetry.rssi`: advertisements throttled to one every 250 ms per phone (`source: advertisement`, with `peer` for a phone not linked yet) and a reading on each open connection every second (`source: link`). Foxy measured differences of 10 to 25 dB between the two scales on the same pair of phones, so they must never be compared with each other. The peripheral side cannot read signal strength on either platform. Nothing uses the readings yet: the touch gesture still comes only from the accelerometer.

## Test evidence

Run on 20 Dec 2026 on a Mac (8 GB RAM), without phones.

- **Java logic** (`BleFramingTest` 16 tests, `BleRotationTest` 10 tests), on a plain JDK 17 and in Gradle: `./gradlew :cake_nearby:compileDebugJavaWithJavac :cake_nearby:testDebugUnitTest --rerun-tasks` in the preview app, BUILD SUCCESSFUL. Results: `BleFramingTest` 16/16, `BleRotationTest` 10/10, `FramedSocketTest` 4/4, `NearbyHapticPatternsTest` 9/9. Covered: golden UUIDs, records and chunks; any fragmentation and coalescing; invalid headers rejected before their body; 8192-byte frames at every MTU from 23 to 517; MTU changes mid-frame; ordering under concurrent sends; disconnection mid-frame resending the same bytes; lost acknowledgements without duplicates; 252 random connection drops (210 of them inside a record) delivering everything once and in order; the store bound; admission and token rules; the door; rotation within and above the budget, liveness (waiting is not unreachable, a leaving member reported once after 20 s), the limit shrink, pinning, draining and stalled attempts.
- **Android platform classes** (`BleSession`, `BleCentral`, `BlePeripheral`, `BleDriver`): compile without warnings under `javac -Xlint:all` against `android-36/android.jar`, and in the Gradle build above. The plugin manifest merges (`processDebugManifest`).
- **Swift logic**: the same scenarios as a Swift program, 2538 checks, 0 failures.
- **Java and Swift agree**: identical golden values, identical scheduler action traces, identical model figures to the millisecond, and 300 of 300 random stream vectors identical (both roles, MTU 23 to 522, up to 12 frames of up to 8192 bytes, with and without CLOSE).
- **Swift platform code**: every file in `ios/Classes` typechecks with `swiftc -typecheck` for `arm64-apple-ios15.0` and `arm64-apple-ios13.0` against the iPhone SDK, exit code 0. No Xcode build was run.
- **Dart**: `flutter test` passes the whole package (38 tests), including `test/nearby_radio_test.dart`: selection defaults, channel names, telemetry, and the hub's failure codes and readings. The selection test also passes with `--dart-define=CAKE_NEARBY_TRANSPORT=ble`. `flutter analyze` reports no errors or warnings; the remaining infos are style lints in files this work did not touch.

Not tested: anything on a radio. Discovery, connection set-up time, MTU, throughput, connection limits, the permission prompts, Bluetooth turned off mid-session, background behaviour and the advertisement contents as seen by a scanner are all unverified.

## Physical test plan

Devices: iPhone SE (3rd generation), iPhone 15, and at least one Android 12+ phone (an emulator has no usable BLE radio). Build both apps with `--dart-define=CAKE_NEARBY_TRANSPORT=ble`. Keep nRF Connect on a spare phone.

1. **Advertisement.** Start a responder. In nRF Connect: exactly one 128-bit service UUID, connectable, no name, no manufacturer or service data. Restart: the UUID changes. Leave the screen, cancel, finish: the advertisement disappears within a second. On the finder side, nothing is advertised at any time.
2. **Two devices, every pair and direction.** iPhone SE ↔ iPhone 15, each iPhone ↔ Android, each side once as initiator and once as responder. Pair, compare the code, transfer a Guardian and run a 2-of-2 multisig. Note the time from touch to `connected`, and the negotiated MTU (log it).
3. **Permissions and state.** First run: the prompt appears when the Nearby screen opens, not before. Deny: `bluetooth-permission`. Bluetooth off before start: `bluetooth-off`. Turn Bluetooth off mid-transfer: `failed` once and the screen fails cleanly on both phones. An Android 11 phone: `bluetooth-unsupported`.
4. **Loss.** Two devices: walk away or force-quit one side mid-transfer; the other reports `disconnected` once, within the supervision timeout. Hub within budget: a member leaves; the hub reports it after about 20 s, the member after 45 s.
5. **Door.** With nRF Connect, connect to a waiting responder and subscribe without writing: dropped after 3 s (Android) or refused (iOS) while a real initiator can still pair. Write random bytes: turned away at once.
6. **Rotation.** With fewer than 8 phones, build a test hub with the budget set to 2 (`BleRotation.BUDGET` in Java and `BleRotation.budgetLimit` in Swift) and use 4 or more members. Run a multisig ceremony; confirm that no member is reported disconnected while waiting, that the finish arrives within 60 s, and log the cycle time. If 16 phones are ever available, repeat with the real budget and time every phase against the estimates above.
7. **Throughput.** Log bytes and time per visit; compare with the 3 to 8.5 KB/s assumption. This decides whether L2CAP is needed.
8. **Background.** Background the finder during discovery: scanning stops (no new candidates) and resumes on return.
9. **Signal strength.** Log `NearbyTelemetry.rssi` at touch distance, 30 cm and 2 m, for both sources, on each pair of phones.
10. **Concurrent connections.** With a watch or earbuds connected to the hub phone, check that the limit shrink works and nothing hangs.

## Known limits and risks

- Throughput, as above. Large groups may be slow enough to strain the 10-minute group session.
- iOS peripherals cannot disconnect a central. A misbehaving central that stays connected keeps one of the phone's connection slots until it leaves; it cannot take the Nearby slot.
- Android vendors differ in connection limits, MTU behaviour and status codes; the limit detection on Android is a heuristic.
- Whether Android resumes advertising by itself after a connection ends differs by version; the peripheral restarts it explicitly after every connection change while it waits.
- The Generic Access device name is readable by connected phones (see Privacy).
