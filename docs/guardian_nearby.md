# Share nearby: handing a Guardian to Cupcake by touching phones

"Share nearby" lets a Cake Wallet user give one Guardian share to a custodian
who holds Cupcake, with the two phones next to each other: no copying, pasting
or switching between apps. It builds on the Guardian custody protocol
([`guardians.md`](guardians.md) §3.5) and on a new reusable engine,
[`packages/cake_nearby`](../packages/cake_nearby/README.md).

![Nearby custody demo](community/nearby.gif)

## 1. User flow

| Step | Cake Wallet (owner) | Cupcake (custodian) |
|---|---|---|
| 1 | Guardians → a Guardian card → **Share nearby** | Offline Guardians → **Receive nearby** → local name for the owner |
| 2 | Searching for the other phone | Searching for the other phone |
| 3 | "Touch the phones together": both users tap the tops of the phones | Same, at the same moment |
| 4 | Five symbols are shown; the users compare them and tap **They match** | Same symbols, **They match** |
| 5 | Device owner authentication, then the Guardian is sealed and sent | Device owner authentication, then the Guardian is saved |
| 6 | "Guardian in custody": the receipt was verified | "Guardian saved" |

If the touch gesture is not detected, **Connect without touching** appears after
6 seconds on both phones; each user must press it, or touch after the other
pressed it. A movement of a phone from before, while its user was only
waiting, never counts as that user's touch. If a Guardian already has a
custodian, Cake Wallet first asks to start a new invitation, as in the manual
wizard; the previous custodian keeps their copy.

## 2. Architecture

```mermaid
flowchart TB
  subgraph CW["Cake Wallet"]
    UI1["GuardianRecoveryPage<br/>Share nearby action"]
    VM["GuardianBackupViewModel<br/>beginNearbyCustody · prepareCupcake · confirmCupcake"]
  end
  subgraph CC["Cupcake"]
    UI2["GuardianCustodyPage<br/>Receive nearby action"]
  end
  subgraph GT["packages/guardian_transfer"]
    GN["GuardianNearby<br/>custody protocol, labels, brands"]
    HPKE["Transfer.swift / Vault.swift<br/>HPKE + Secure Enclave"]
  end
  subgraph NB["packages/cake_nearby (generic)"]
    EXP["NearbyExperience<br/>animation + haptics"]
    SES["NearbySession<br/>discovery · touch · pairing · deadline"]
    PAIR["NearbyPairing<br/>commit-reveal X25519 · code · AES-256-GCM"]
    TR["NearbyTransport<br/>MultipeerConnectivity · CoreMotion · Core Haptics"]
  end
  UI1 --> VM --> GN
  UI2 --> GN
  GN --> EXP --> SES --> PAIR --> TR
  GN --> HPKE
```

`cake_nearby` knows nothing about Guardians. It receives a purpose string,
labels, a brand (logo layers and palette) and a protocol callback.
`guardian_transfer` supplies those for Guardian custody and reuses the existing
HPKE packets, so the Guardian stays end-to-end encrypted to the custodian's
Secure Enclave key inside the nearby channel.

### Why not NFC

iOS gives third-party apps no NFC peer-to-peer mode; NameDrop is not available
to apps. NFC host card emulation exists only in the EEA, needs an entitlement
granted for payments and similar credentials, and shows system sheets that
would hide the experience. The engine uses MultipeerConnectivity (Bluetooth and
peer-to-peer Wi-Fi, no internet) and starts on a physical tap detected by both
accelerometers. Security never relies on the radio or on proximity.

## 3. Protocol

```mermaid
sequenceDiagram
  autonumber
  participant CW as Cake Wallet (initiator)
  participant C as Cupcake (responder)
  Note over CW,C: Radio link (untrusted)
  CW->>C: touch (accelerometer)
  C->>CW: touch (within 1.5 s)
  Note over CW,C: NearbyPairing
  CW->>C: hello {v: 1, purpose: cake.guardian.custody/1}
  C->>CW: commit = H(purpose, pkR, nR)
  CW->>C: key {pkI, nI}
  C->>CW: reveal {pkR, nR}
  Note over CW: check commitment
  Note over CW,C: code = 5 of 64 symbols from H(transcript)<br/>users compare and confirm
  CW-->>C: [AES-GCM] ready
  C-->>CW: [AES-GCM] ready
  Note over CW,C: Guardian custody over the verified channel
  CW-->>C: [AES-GCM] offer (new invitation)
  Note over C: answerOffer: new Secure Enclave key
  C-->>CW: [AES-GCM] reply (custody-key)
  Note over CW: device authentication, HPKE seal of the share
  CW-->>C: [AES-GCM] deposit (HPKE packet)
  Note over C: device authentication, open, validate, store
  C-->>CW: [AES-GCM] receipt
  Note over CW: verify receipt, mark delivered
  CW-->>C: [AES-GCM] done
```

- **Pairing:** each side uses an ephemeral X25519 key. The responder commits
  to its key and nonce before it sees the initiator's; the initiator reveals
  before it sees the responder's. The transcript binds the purpose, both keys
  and both nonces.
- **Verification code:** 30 bits shown as five symbols from a fixed set of 64
  (16 shapes in 4 colors, each with a name that can be said aloud and that
  VoiceOver reads, such as "blue diamond"), so a man in the middle has one
  guess in about a billion per attempt, and every attempt needs both users to
  start over and confirm.
- **Channel:** HKDF-SHA256 derives one AES-256-GCM key per direction. The
  message counter is the nonce, ordering is strict, and the purpose and
  direction are associated data. Modified, replayed or reordered frames end
  the session.
- **Guardian layer:** the offer, reply, deposit and receipt are the same packets
  as the copy/QR flow, validated by type prefix and size. The deposit is still
  HPKE-sealed to the custodian's Secure Enclave key.

### Session states

```mermaid
stateDiagram-v2
  [*] --> searching
  searching --> found: peer connected
  found --> linking: both phones touched
  linking --> verify: keys exchanged
  verify --> working: both users confirmed
  working --> done: receipt verified
  searching --> failed
  found --> failed
  linking --> failed
  verify --> failed: codes differ / cancel
  working --> failed
  failed --> [*]
  done --> [*]
```

Every session has a 2-minute deadline and is single use. Cancelling on either
phone ends both. In Cupcake, an interrupted exchange pauses the pending reply so
that it does not appear as a setup to resume. In Cake Wallet, an exchange
interrupted before sealing restores the Guardian's previous custody state; after
sealing the new record is kept so its receipt can still be verified manually.

## 4. Security and privacy

| Threat | Mitigation |
|---|---|
| Eavesdropping on the radio | Everything after pairing is AES-256-GCM; the Guardian is also HPKE-sealed to the custodian's Secure Enclave key. |
| Man in the middle or relay | Commit-reveal pairing and the code compared by both users. A relay that only forwards bytes cannot read or change them. |
| Forcing a matching code | Commitment before reveal: one guess at 2⁻³⁰ per attempt. |
| Replay or reuse of a session | Ephemeral keys, strict counters, single-use sessions, 2-minute deadline. |
| Using a session for something else | Purpose bound in hello, commitment, transcript and associated data; a responder waiting for Guardian custody refuses other purposes. |
| Sending without the owner's intent | Only while "Share nearby" is open; the share is sealed only after the code is confirmed and device owner authentication. |
| Saving without the custodian's intent | Only while "Receive nearby" is open; Cupcake requires device owner authentication to save. |
| Tracking | Random peer name per session; no user, device or wallet name is advertised. |
| A third device joining | One invitation at a time and one peer per session; a session that another device reaches anyway is closed. Frames from any other peer are dropped. |

**Known limits.**

- **Denial of service:** anyone nearby can disturb or abort a session.
- **Who is advertising:** while a share or receive screen is open, the device
  advertises the Bonjour service `_cake-nearby._tcp`. A nearby observer can tell
  that someone is using this feature, but not who or which wallet.
- **Connect without touching:** this fallback removes the proximity gate; the
  code comparison still protects the exchange.
- **What the code cannot catch:** it confirms that the two phones talk to each
  other directly. Confirming that the person holding the other phone is the
  intended custodian is up to the users, as with any Guardian.

### Review against known attack classes

| Attack class | Applies? | Why |
|---|---|---|
| NFC relay, skimming, eavesdropping, tag spoofing | No | No NFC is used. |
| Bluetooth pairing attacks (KNOB, BIAS, BLURtooth, Method Confusion) | No | No Bluetooth pairing or link keys are used; the radio link is untrusted and all security is at the application layer. |
| Relay / man in the middle on the radio | Detected | A relay that changes keys produces different codes on the two phones (2⁻³⁰ to force a match); one that only forwards bytes cannot read or modify them. |
| Commitment bypass ("choose the key after seeing the other") | No | The responder commits before seeing the initiator's key; the initiator reveals before seeing the responder's. Tested. |
| Invalid-curve / low-order X25519 points | No | An all-zero shared secret is rejected; X25519 has no invalid-curve inputs. |
| AES-GCM nonce reuse | No | Separate key per direction, counter nonces, single-use keys. |
| Replay, reordering, truncation, bit flipping | No | Strict counters and authentication; any failure ends the session. Tested. |
| Downgrade | No | One protocol version; the responder rejects any other. |
| Cross-protocol use of a session | No | Purpose bound in four places; the responder refuses other purposes. Tested. |
| Parser attacks | Low | Frames ≤ 6 KiB of JSON decoded with the Dart SDK parser; Guardian packets ≤ 2200 characters with a fixed prefix; streams and resources are refused natively. |
| Denial of service | Yes | Anyone in radio range can disturb a session (unavoidable for any radio). It fails closed; nothing is sent or saved. |
| Vulnerabilities in iOS radio stacks (for example AWDL, CVE-2020-3843) | iOS | Fixed by Apple through iOS updates. The service is only active while a share or receive screen is open. |
| Users confirming without comparing | Human | The main residual risk of any code comparison. An attacker must also be physically next to the users at that moment and win the radio race. |

Dependencies: `cryptography` 2.9.0 and `crypto` 3.0.7 have no published
advisories in OSV (checked 2026-11-30).

## 5. Experience design

The animation is drawn by `NearbyPainter` from `NearbyVisuals` (stateless,
one `RepaintBoundary`) and runs at the display refresh rate. Each app's mark is
a cloud of fine particles: it forms the mark, and during the exchange the mark
leaves through the top edge, towards the other phone, while the other app's
mark falls in from the top. Held top to top, the two screens read as one
movement.

| Phase | Visual | Haptics (Core Haptics) |
|---|---|---|
| Searching | A cloud of particles turns on a sphere over the app's glow | — |
| Other phone near | The particles fly in and form the app's mark; a light in the brand colors runs along the top edge, where the other phone is; the mark hops towards that edge to show where to touch | A swell, then a calm heartbeat at each hop |
| Touch | A light wave runs down the screen; the mark gives a short squeeze | A crisp knock and a fading rumble |
| Code | The mark moves up; the five symbols spring into place | One tick per symbol |
| Transfer | The mark dissolves from the top down, its particles rising out through the top edge | A tick |
| Done | The other app's mark falls in from the top and forms; the edge light fades | Success pattern |
| Failed | The mark fades to grey and the screen shakes (not when the user cancelled) | Error pattern (not when the user cancelled) |

"Reduce Motion" is respected: no particles, hop or squeeze, and the marks
cross-fade. Texts are localized and announced by VoiceOver; the layout was
tested on a 375 × 667 pt screen at 100% and 130% text size.

## 6. Integration notes

- **Packages:** `packages/cake_nearby` is new. `guardian_transfer` depends on it
  through a relative path, so Cupcake gets it through the same
  `external/cake_wallet` submodule.
- **Dependencies:** `cryptography` (already used by Cake Wallet) and `crypto`.
  Cupcake gains `cryptography` transitively.
- **Info.plist** (both apps): `NSLocalNetworkUsageDescription` and
  `NSBonjourServices` = `_cake-nearby._tcp`, `_cake-nearby._udp`. In Cake Wallet
  they are in `ios/Runner/InfoBase.plist`. iOS asks for local network
  permission the first time.
- **Availability:** the same phones as Cupcake custody
  (`GuardianNearby.available`): iOS 17+ with Secure Enclave, or Android 12+ with
  a hardware Keystore. Other platforms do not show the actions. An iPhone and an
  Android phone only find each other with the same transport on both, see the
  [transport notes](../packages/cake_nearby/docs/transport-migration.md).
- **Localization:** the new strings are in the `guardian_transfer` package ARB
  files (English, Spanish, French, German). Cupcake only declares English and
  Polish as supported locales, so it shows the English strings until it adds
  more locales.
- **Reusing the engine:** see `packages/cake_nearby/README.md`. A new feature
  needs its own versioned purpose, labels, a brand and a protocol callback.

## 7. Verification

Run the [adapter tests](../packages/cake_nearby/README.md#tests) and the [device checks](community/TESTING.md). Use two separate phones. The demo is from an earlier build and illustrates the interaction only.
