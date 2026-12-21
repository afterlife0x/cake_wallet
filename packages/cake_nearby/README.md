# cake_nearby

Flutter adapter for iOS and Android for [Nearby Protocol](../nearby_protocol/README.md). The standalone Dart SDK owns pairing and encrypted messaging.

The nearby engine of Cake Wallet and Cupcake: a secure, short-range
interaction between phones that are in the same place. It finds the other
phone, starts when both users act (they touch the phones together, or choose
to connect without touching), pairs them with a verification code the users
compare, and then runs a feature's protocol over an encrypted channel bound to
that feature.

It is a reusable package: the engine knows nothing about the features built
on it. Today they are:

- **Guardian custody** (`guardian_transfer`): "Share nearby" in Cake Wallet,
  "Receive nearby" in Cupcake.
- **Multisig** (`cake_multisig`): creating a group, where one phone links to
  every member at once (hub mode), and signing a payment in person.

For Android and mixed-device setup, see [local network integration](../../docs/community/ANDROID.md).
How the experience and its haptics match iOS on Android, and what an emulator
cannot check: [docs/android.md](docs/android.md).
Guardian custody still needs the iOS vault.

## Contents

- [Why not NFC](#why-not-nfc)
- [How a session runs](#how-a-session-runs)
- [Pairing protocol](#pairing-protocol)
- [Security properties and limits](#security-properties-and-limits)
- [Layers](#layers)
- [API](#api)
- [Building a feature on it](#building-a-feature-on-it)
- [Several devices: hub mode](#several-devices-hub-mode)
- [Host app requirements](#host-app-requirements)
- [Tests](#tests)

## Why not NFC

The gesture signals that both users want to start. Either person can choose
**Connect without touching**. Both must still compare the complete code. Discovery,
motion and network membership do not establish peer identity.

The default iOS route uses MultipeerConnectivity. Android uses DNS-SD and TCP. Apple deprecated MultipeerConnectivity in iOS 27.0. The Network framework replacement (`NearbyLan`, opt-in with `--dart-define=CAKE_NEARBY_LAN=true`) shares Android's wire format, and the migration plan is in [docs/transport-migration.md](docs/transport-migration.md).
For mixed pairs, build the iOS host with `--dart-define=CAKE_NEARBY_LAN=true`
to select Network.framework. Both hosts must use the same route and protocol revision.
A Bluetooth LE transport for iOS and Android 12+, which needs no network and no
shared Wi-Fi, is opt-in with `--dart-define=CAKE_NEARBY_TRANSPORT=ble` and not yet
tested on phones: [docs/bluetooth.md](docs/bluetooth.md).

## How a session runs

A session has one role on each phone: the **initiator** discovers, the
**responder** advertises. Its state (`NearbyState`) goes through these phases:

| Phase | What happens | What the user sees |
|---|---|---|
| `searching` | The initiator browses and the responder advertises the Bonjour service `_cake-nearby._tcp`, under a random per-session name. | Particles gather; "Looking for the other phone". |
| `found` | The radio link is up; nothing from it is trusted yet. | The app's mark forms; a light runs along the edge where the other phone is. |
| `linking` | Both users acted; the pairing runs. | A wave runs down the screen. |
| `verify` | Both phones show the same five symbols if nobody is in the middle. | Five symbols; **Same symbols** / **Different**. |
| `working` | The feature's protocol runs over the verified channel. | The mark leaves through the top edge. |
| `done` / `failed` | The session ended; `failed` carries a `NearbyFailure` and, when the feature gave one, its own reason (`detail`). | The other app's mark arrives, or the reason. |

**Each user must act.** The session moves on from `found` only when both
users have acted for it:

- touching the phones together: each phone's accelerometer reports a tap
  (above 1.25 g), and the two taps must be within 1.5 s (`touchWindow`);
- or **Connect without touching**, offered after 6 seconds in `found`: it
  counts whenever it is chosen. The other phone still has to act, by choosing
  it too or by touching after it was chosen.

A movement of a phone from before, while its user was only waiting, never
counts as that user's touch.

**Bounds.** A session has a deadline (`timeout`, 2 minutes by default; a
feature that needs longer passes its own). Either user can cancel at any
step, which stops both phones. Before the touch completes, the other phone
may send at most 8 frames (the pairing's first message and an abort); more
ends the session. A frame is at most 6 KiB (`nearbyMaxMessage`), encryption
included; the native link refuses anything over 8 KiB. A feature with more to
send splits it.

## Pairing protocol

```text
I → R  hello   version, purpose
R → I  commit  SHA-256(domain ‖ purpose ‖ pkR ‖ nR)
I → R  key     pkI, nI
R → I  reveal  pkR, nR            (I checks the commitment)
both   T = SHA-256(domain ‖ purpose ‖ pkI ‖ pkR ‖ nI ‖ nR)
       code = 5 symbols of 64 from SHA-256(domain ‖ T)   (30 bits)
       keys = HKDF-SHA256(X25519(sk, pk_peer), salt T) → one key per direction
both   users compare the code; each side sends an encrypted "ready"
```

The 64 symbols are 16 shapes in 4 colors. Each has a name that can be said
aloud (`nearbySymbolName`, for example "blue hexagon"), which VoiceOver reads.
The users compare the symbols on the two screens side by side.

## Security properties and limits

- **Man in the middle:** the responder commits before it sees the initiator's
  key and the initiator reveals before it sees the responder's, so an attacker
  gets one guess at the code per attempt (2⁻³⁰), and every attempt needs both
  users to start again and confirm.
- **Purpose binding:** the purpose (for example `cake.guardian.custody/1`) is in
  the hello, the commitment, the transcript and the AES-GCM associated data.
  A responder waiting for one purpose refuses another.
- **Channel:** separate keys per direction, the message counter as the nonce,
  strict ordering. Modified, replayed or reordered frames end the session
  (`tampered`).
- **Lifetime:** keys are ephemeral and exist only in memory for one session.
- **Privacy:** the peer name is random for each session; nothing on the radio
  identifies the user or the wallet. While a share or receive screen is open,
  a nearby observer can tell that the feature is in use, not who uses it.
- **The touch is a usability gate**, not a security one: "Connect without
  touching" drops the proximity check but not the code check.
- **Out of scope:** denial of service (anyone nearby can jam or abort a
  session), a compromised device, and who holds the other phone: the code
  proves the two phones talk directly, the users decide whether the other
  person is the right one.

The feature protocol keeps its own end-to-end protection where it has one:
Guardian custody still seals the share with HPKE to the custodian's Secure
Enclave key, inside the verified channel.

## Layers

| Layer | File | Role |
|---|---|---|
| Transport | `lib/src/transport.dart`, `ios/Classes/NearbyLink.swift` | Untrusted link for one peer (MultipeerConnectivity, encryption required), touch gesture, Core Haptics (on Android, the same patterns as vibration effects: [docs/android.md](docs/android.md#haptics-ios-to-android)). A closed session stops reporting at once and is kept a few seconds before it is released (`NearbySessions.close`): MultipeerConnectivity can still report a session it is tearing down, and releasing it then crashes the app. |
| Pairing | `../nearby_protocol/lib/nearby_protocol.dart` | Commit-reveal X25519 exchange, verification code, AES-256-GCM `NearbyVerifiedChannel`. |
| Session | `lib/src/session.dart` | Discovery → touch → pairing → feature protocol, with a deadline, cancellation on both phones and observable `NearbyState`. |
| Hub | `lib/src/hub.dart`, `ios/Classes/NearbyHub.swift` | One phone linked to several, one session or socket per link. |
| Experience | `lib/src/ui/` | Full-screen animation, haptics and the code, with each app's brand. Texts come from the feature. Follows Reduce Motion. |

## API

Everything is exported from `package:cake_nearby/cake_nearby.dart`.

| Type | Use |
|---|---|
| `NearbySession(role:, purpose:, transport:, touchWindow:, timeout:)` | One interaction. `run(protocol)` runs it to the end and throws `NearbyException` on failure. `state` is a `ValueListenable<NearbyState>`. `answerCode(bool)`, `touchManually()`, `cancel()` are what the screen calls; `expectClose()` is for the protocol (below). |
| `NearbyRole` | `initiator` (discovers) or `responder` (advertises). |
| `NearbyState` | `phase`, and `code` in `verify`, `failure` and `detail` in `failed`. |
| `NearbyVerifiedChannel` | Given to the protocol: `send(Map)`, `receive([type])`, `close()`. A message is a JSON map that fits in one frame once encrypted. |
| `NearbyFailure` | `timeout`, `cancelled`, `mismatch` (codes differ), `tampered`, `protocol`, `wrongPurpose`, `disconnected`, `operation` (the feature failed; see `detail`). |
| `NearbyException(failure, detail:)` | What `run` throws, and what a protocol throws to fail with its own reason. |
| `NearbyExperience(session:, labels:, protocol:, onFinished:, brand:, peerBrand:)` | The full-screen experience. With `protocol` it runs the session itself; without, it only shows a session the caller runs. |
| `NearbyLabels` | Every text of the experience, localized by the feature, including `failure(failure, detail)`. |
| `NearbyBrand` | Each app's mark and colors (`NearbyBrand.neutral(color)` for none). |
| `NearbySymbol`, `nearbySymbolName` | Draw a code symbol; its spoken name. |
| `NearbyHaptics.play(pattern)` | The engine's haptic patterns, for screens around a session. |
| `NearbyTransport` | The radio interface. `NearbyIosTransport` is the real one; tests pass an in-memory one. |
| `NearbyHub` | Hub mode: `start()`, `newLink()` (a `NearbyTransport` for one more phone), `stop()`. |

### Concurrency and lifetime

Await each send to apply backpressure. The channel captures JSON values when
you call `send`. Overlapping sends are serialized in call order. Reads also
run in order, independently of writes. A local cancellation releases pending
reads. Application work such as saving a file needs its own cancellation
handling. An acknowledged send only means the transport accepted the frame.
Use a protocol receipt before reporting that the peer saved anything.

The 6,144-byte limit applies to the complete encoded frame, including the
envelope and Base64 overhead. Split larger messages at the feature layer.
The receive queue holds up to 256 frames. Avoid creating unbounded lists of
pending operations. On a send failure, discard the session and start a fresh
one. Use a single native hub at a time and call `stop()` in a `finally`
block. Concurrent links wait for the same startup. A failed startup can be
retried. Create new links after a stop.

## Building a feature on it

```dart
final session = NearbySession(role: NearbyRole.initiator, purpose: "cake.example/1");
final done = await Navigator.of(context).push<bool>(MaterialPageRoute(
  builder: (page) => NearbyExperience(
    session: session,
    labels: myLabels, // NearbyLabels, localized by the feature
    brand: myBrand,
    peerBrand: otherAppBrand,
    protocol: (channel) async {
      await channel.send({"t": "request", "value": "..."});
      session.expectClose(); // the other phone may close after its reply
      final reply = await channel.receive("reply");
    },
    onFinished: (ok) => Navigator.of(page).pop(ok),
  ),
));
```

Rules for a feature:

- **A new versioned purpose** for each feature and protocol version
  (`"cake.example/1"`), the same on both phones.
- **Validate every received field.** Never act on data from the channel
  before the session reached `working`; the engine only hands the channel over
  after the code was confirmed on both phones.
- **The end of the protocol.** Call `session.expectClose()` just before
  sending, or just after receiving, the last message: from then on the other
  phone closing the link is the normal end, not a failure.
- **Failing with a reason.** Tell the other phone over the channel first (for
  example `{"t": "error", "code": "sameBackup"}`), then throw
  `NearbyException(NearbyFailure.operation, detail: code)`. Both screens then
  show that reason through `NearbyLabels.failure`. Map only codes the feature
  knows to its own texts; never show text received from the other phone.
- **One session per interaction.** A `NearbySession` runs once; create it
  outside any `build`.
- **Accessibility.** Pass localized labels. The experience follows Reduce
  Motion, and the symbols have spoken names.

## Several devices: hub mode

A feature that needs one phone linked to several others at once (multisig
group creation, where a coordinator links to every member) uses `NearbyHub`
(`lib/src/hub.dart`, `ios/Classes/NearbyHub.swift`, channel
`cake.nearby.hub`):

- Each `NearbyHub.newLink()` is an ordinary `NearbyTransport`. The coordinator
  runs one `NearbySession` per link, as the initiator, each with its own touch
  and verification code. The other phones use the usual single-peer transport
  as responders and need nothing new.
- On the default iOS route each link has its own `MCSession` with exactly one peer, so links
  never share a session and a peer that reaches one link cannot see another.
  Links are filled one at a time, in the order their sessions start. A tap
  goes to the link waiting for its touch.
- A link closes when its session ends, safely as for one peer. A feature that
  needs every device until its last step keeps every session's protocol
  running until then.

The pairing, the code and the channel are the same as for two phones; the hub
only multiplies the links.

## Host app requirements

- iOS 13 or later for this adapter. Guardian custody requires iOS 17.
  Declare `NSLocalNetworkUsageDescription` and list `_cake-nearby._tcp`,
  `_cake-nearby._udp` and `_cake-link-v1._tcp` under `NSBonjourServices`.
- Android API 24 or later. Declare `android.permission.INTERNET` in the
  host manifest for socket access. The plugin declares network state and
  vibration permissions. Test with local discovery allowed on the Wi-Fi network.
- The [Android driver](android/src/main/java/com/cakewallet/cake_nearby)
  and [Apple LAN driver](ios/Classes/NearbyLan.swift) pass untrusted frames to
  the same pairing implementation. Only exchange feature data through the
  verified channel. Discovery and gesture messages are visible on the LAN.

## Tests

Run from the root of Cake Wallet with Flutter dependencies resolved.

```sh
(cd packages/cake_nearby && flutter pub get && flutter test)
flutter test test/guardian_nearby_test.dart test/guardian_nearby_custody_state_test.dart
```

The protocol tests use simulated transports. Repeat the [device checks](../../docs/community/TESTING.md) on real phones.
