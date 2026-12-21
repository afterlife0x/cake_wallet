// Built on Multipeer Connectivity, which Apple deprecated in iOS 27.0
// ("Use Network Framework instead"). It stays the iOS default until NearbyLan
// passes the device checks in docs/transport-migration.md.
import CoreHaptics
import CoreMotion
import Flutter
import MultipeerConnectivity
import UIKit

/// Short-lived local link between two nearby devices running Cake apps.
///
/// The radio link is treated as untrusted. Security comes from the Dart
/// pairing (the nearby_protocol package): a commit-reveal key exchange whose short code both
/// users compare, then an AES-GCM channel. MultipeerConnectivity encryption is
/// a second layer, not the security boundary.
final class NearbyLink: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate,
  MCNearbyServiceBrowserDelegate
{
  static let serviceType = "cake-nearby"
  static let maxMessage = 8192
  // A firm tap of two phones peaks well above walking or handling (< 0.8 g).
  static let bumpThreshold = 1.25
  static let bumpDebounce: TimeInterval = 0.8

  private let channel: FlutterMethodChannel
  private var session: MCSession?
  private var advertiser: MCNearbyServiceAdvertiser?
  private var browser: MCNearbyServiceBrowser?
  /// The connected peer, and the one being connected to. A session holds at
  /// most one: other peers are neither invited nor accepted, and are cut off
  /// if they reach the session anyway.
  private var peer: MCPeerID?
  private var pending: MCPeerID?
  private let motion = CMMotionManager()
  private var lastBump = Date.distantPast
  private let haptics = NearbyHaptics()

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "start":
      guard let role = call.arguments as? String, ["discover", "advertise"].contains(role) else {
        return result(FlutterError(code: "invalid", message: nil, details: nil))
      }
      start(discovering: role == "discover")
      result(nil)
    case "stop":
      stop()
      result(nil)
    case "send":
      guard let data = (call.arguments as? FlutterStandardTypedData)?.data,
        data.count <= Self.maxMessage, let session, let peer
      else { return result(FlutterError(code: "invalid", message: nil, details: nil)) }
      do {
        try session.send(data, toPeers: [peer], with: .reliable)
        result(nil)
      } catch {
        result(FlutterError(code: "send", message: nil, details: nil))
      }
    case "haptic":
      haptics.play(call.arguments as? String ?? "")
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func emit(_ event: String, _ value: Any? = nil) {
    dispatchPrecondition(condition: .onQueue(.main))
    channel.invokeMethod(event, arguments: value)
  }

  private func start(discovering: Bool) {
    stop()
    // A fresh random name per session: nothing identifies the user or wallet.
    let name = "g-" + UUID().uuidString.prefix(8).lowercased()
    let me = MCPeerID(displayName: name)
    let session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
    session.delegate = self
    self.session = session
    if discovering {
      let browser = MCNearbyServiceBrowser(peer: me, serviceType: Self.serviceType)
      browser.delegate = self
      browser.startBrowsingForPeers()
      self.browser = browser
    } else {
      let advertiser = MCNearbyServiceAdvertiser(
        peer: me, discoveryInfo: nil, serviceType: Self.serviceType)
      advertiser.delegate = self
      advertiser.startAdvertisingPeer()
      self.advertiser = advertiser
    }
    haptics.prepare()
    startMotion()
  }

  private func stop() {
    advertiser?.delegate = nil
    advertiser?.stopAdvertisingPeer()
    browser?.delegate = nil
    browser?.stopBrowsingForPeers()
    if let session { NearbySessions.close(session) }
    advertiser = nil
    browser = nil
    session = nil
    peer = nil
    pending = nil
    motion.stopDeviceMotionUpdates()
  }

  private func startMotion() {
    guard motion.isDeviceMotionAvailable, let active = session else { return }
    lastBump = .distantPast
    motion.deviceMotionUpdateInterval = 1.0 / 100.0
    motion.startDeviceMotionUpdates(to: .main) { [weak self, weak active] data, _ in
      guard let self, let active, active === self.session,
        let a = data?.userAcceleration else { return }
      let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
      let now = Date()
      if magnitude > Self.bumpThreshold, now.timeIntervalSince(lastBump) > Self.bumpDebounce {
        lastBump = now
        emit("bump")
      }
    }
  }

  // MARK: Discovery

  func browser(
    _ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
    withDiscoveryInfo info: [String: String]?
  ) {
    DispatchQueue.main.async {
      guard browser === self.browser, self.peer == nil, self.pending == nil,
        let session = self.session else { return }
      self.pending = peerID
      browser.invitePeer(peerID, to: session, withContext: nil, timeout: 15)
    }
  }

  func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

  func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
    DispatchQueue.main.async {
      guard browser === self.browser else { return }
      self.emit("failed", "unavailable")
    }
  }

  func advertiser(
    _ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void
  ) {
    // One peer per session. Later invitations are refused.
    DispatchQueue.main.async {
      guard advertiser === self.advertiser, self.peer == nil, self.pending == nil,
        let session = self.session, session.connectedPeers.isEmpty else {
        return invitationHandler(false, nil)
      }
      self.pending = peerID
      invitationHandler(true, session)
    }
  }

  func advertiser(
    _ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error
  ) {
    DispatchQueue.main.async {
      guard advertiser === self.advertiser else { return }
      self.emit("failed", "unavailable")
    }
  }

  // MARK: Session

  func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
    DispatchQueue.main.async {
      guard session === self.session else { return }
      switch state {
      case .connected where self.peer == nil && peerID == self.pending:
        self.peer = peerID
        self.pending = nil
        self.advertiser?.stopAdvertisingPeer()
        self.browser?.stopBrowsingForPeers()
        self.emit("connected")
      case .connected:
        // Not the peer this session chose: fail closed rather than share the
        // session with a third device.
        self.emit("failed", "extra-peer")
        self.stop()
      case .notConnected where peerID == self.peer:
        self.peer = nil
        self.emit("disconnected")
      case .notConnected where peerID == self.pending:
        // The invitation failed: another nearby device may be tried.
        self.pending = nil
      default:
        break
      }
    }
  }

  func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
    DispatchQueue.main.async {
      guard session === self.session, peerID == self.peer, data.count <= Self.maxMessage else {
        return
      }
      self.emit("message", FlutterStandardTypedData(bytes: data))
    }
  }

  func session(
    _ session: MCSession, didReceive stream: InputStream, withName streamName: String,
    fromPeer peerID: MCPeerID
  ) {
    stream.close()
  }

  func session(
    _ session: MCSession, didStartReceivingResourceWithName resourceName: String,
    fromPeer peerID: MCPeerID, with progress: Progress
  ) {
    progress.cancel()
  }

  func session(
    _ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
    fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?
  ) {}
}

/// Custom Core Haptics patterns that follow the nearby animation.
/// Devices without Core Haptics fall back to UIKit feedback generators.
final class NearbyHaptics {
  private var engine: CHHapticEngine?

  func prepare() {
    guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, engine == nil else { return }
    do {
      let engine = try CHHapticEngine()
      engine.playsHapticsOnly = true
      engine.isAutoShutdownEnabled = true
      engine.resetHandler = { [weak engine] in try? engine?.start() }
      try engine.start()
      self.engine = engine
    } catch {
      engine = nil
    }
  }

  func play(_ name: String) {
    prepare()
    guard let engine, let events = Self.pattern(name) else { return fallback(name) }
    do {
      let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
      try engine.start()
      try player.start(atTime: CHHapticTimeImmediate)
    } catch {
      fallback(name)
    }
  }

  private static func transient(_ time: TimeInterval, _ intensity: Float, _ sharpness: Float)
    -> CHHapticEvent
  {
    CHHapticEvent(
      eventType: .hapticTransient,
      parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
      ], relativeTime: time)
  }

  private static func continuous(
    _ time: TimeInterval, _ duration: TimeInterval, _ intensity: Float, _ sharpness: Float,
    attack: TimeInterval = 0, decay: TimeInterval = 0
  ) -> CHHapticEvent {
    CHHapticEvent(
      eventType: .hapticContinuous,
      parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
        CHHapticEventParameter(parameterID: .attackTime, value: Float(attack)),
        CHHapticEventParameter(parameterID: .decayTime, value: Float(decay)),
        CHHapticEventParameter(parameterID: .sustained, value: 0),
      ], relativeTime: time, duration: duration)
  }

  private static func pattern(_ name: String) -> [CHHapticEvent]? {
    switch name {
    // A soft heartbeat in time with each ripple while searching.
    // A calm heartbeat while waiting for the touch: a soft, low "lub" and a
    // weaker "dub" a quarter of a second later, like a resting heart.
    case "pulse":
      return [transient(0, 0.42, 0.08), transient(0.24, 0.24, 0.05)]
    // The other phone appeared: a gentle swell.
    case "approach":
      return [continuous(0, 0.45, 0.45, 0.25, attack: 0.4, decay: 0.05)]
    // Phones touched: a crisp knock followed by a fading rumble.
    case "connect":
      return [transient(0, 1.0, 0.75), continuous(0.02, 0.38, 0.55, 0.12, decay: 0.36)]
    // Each verification symbol settling into place.
    case "tick":
      return [transient(0, 0.55, 0.6)]
    case "success":
      return [transient(0, 0.6, 0.45), transient(0.14, 1.0, 0.7), continuous(0.16, 0.3, 0.3, 0.1, decay: 0.28)]
    case "error":
      return [transient(0, 0.85, 0.9), transient(0.1, 0.85, 0.9), transient(0.2, 0.85, 0.9)]
    default:
      return nil
    }
  }

  private func fallback(_ name: String) {
    switch name {
    case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
    case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
    case "connect": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    case "tick": UISelectionFeedbackGenerator().selectionChanged()
    case "pulse", "approach": UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
    default: break
    }
  }
}

/// Closes MultipeerConnectivity sessions safely. MultipeerConnectivity keeps
/// delivering state changes for a session it is tearing down, with peer IDs
/// it then releases itself: a session released with such a callback in
/// flight crashes the app (seen when a group's links closed together). A
/// closed session stops reporting at once and is kept a while longer.
enum NearbySessions {
  private static var closing: [MCSession] = []

  /// Call on the main thread.
  static func close(_ session: MCSession) {
    session.delegate = nil
    session.disconnect()
    closing.append(session)
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
      closing.removeAll { $0 === session }
    }
  }
}
