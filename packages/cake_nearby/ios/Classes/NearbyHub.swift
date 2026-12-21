// Built on Multipeer Connectivity, which Apple deprecated in iOS 27.0
// ("Use Network Framework instead"). It stays the iOS default until NearbyLan
// passes the device checks in docs/transport-migration.md.
import CoreMotion
import Flutter
import MultipeerConnectivity
import UIKit

/// The coordinator's side of a multi-device nearby interaction: one device
/// keeps a separate link to each of several nearby devices at once.
///
/// Each link has its own `MCSession` with exactly one peer, so links never
/// share a session and a peer reaching one link cannot see another. Links are
/// filled one at a time: when Dart asks a link to "seek", the hub invites one
/// discovered device that no other link holds. The devices on the other side
/// use the ordinary single-peer `NearbyLink` in advertise mode.
///
/// As with `NearbyLink`, the radio is untrusted: every link is paired in Dart
/// with its own verification code before any data is used.
final class NearbyHub: NSObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate {
  static let maxLinks = 15

  private final class Link {
    let session: MCSession
    var peer: MCPeerID?
    var pending: MCPeerID?
    init(session: MCSession) { self.session = session }
  }

  private let channel: FlutterMethodChannel
  private var me: MCPeerID?
  private var browser: MCNearbyServiceBrowser?
  private var links: [Int: Link] = [:]
  // Match peers in the order callers request a link.
  private var seeking: [Int] = []
  /// Discovered devices not yet invited, oldest first.
  private var available: [MCPeerID] = []
  private let motion = CMMotionManager()
  private var lastBump = Date.distantPast

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let id = args?["link"] as? Int
    switch call.method {
    case "start":
      start()
      result(nil)
    case "seek":
      guard let id, id >= 0, me != nil else { return result(invalid) }
      if links[id] == nil {
        guard links.count < Self.maxLinks, let me else { return result(invalid) }
        let session = MCSession(peer: me, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        links[id] = Link(session: session)
      }
      guard let link = links[id], link.peer == nil else { return result(invalid) }
      if !seeking.contains(id) { seeking.append(id) }
      inviteNext()
      result(nil)
    case "send":
      guard let id, let link = links[id], let peer = link.peer,
        let data = (args?["data"] as? FlutterStandardTypedData)?.data,
        data.count <= NearbyLink.maxMessage
      else { return result(invalid) }
      do {
        try link.session.send(data, toPeers: [peer], with: .reliable)
        result(nil)
      } catch {
        result(FlutterError(code: "send", message: nil, details: nil))
      }
    case "close":
      if let id, let link = links.removeValue(forKey: id) {
        seeking.removeAll { $0 == id }
        NearbySessions.close(link.session)
        inviteNext()
      }
      result(nil)
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private var invalid: FlutterError { FlutterError(code: "invalid", message: nil, details: nil) }

  private func emit(_ event: String, _ value: Any? = nil) {
    dispatchPrecondition(condition: .onQueue(.main))
    channel.invokeMethod(event, arguments: value)
  }

  private func start() {
    stop()
    // A fresh random name: nothing identifies the user or wallet.
    let me = MCPeerID(displayName: "g-" + UUID().uuidString.prefix(8).lowercased())
    self.me = me
    let browser = MCNearbyServiceBrowser(peer: me, serviceType: NearbyLink.serviceType)
    browser.delegate = self
    browser.startBrowsingForPeers()
    self.browser = browser
    startMotion()
  }

  private func stop() {
    browser?.delegate = nil
    browser?.stopBrowsingForPeers()
    browser = nil
    for link in links.values { NearbySessions.close(link.session) }
    links = [:]
    seeking = []
    available = []
    me = nil
    motion.stopDeviceMotionUpdates()
  }

  private func startMotion() {
    guard motion.isDeviceMotionAvailable, let active = me else { return }
    lastBump = .distantPast
    motion.deviceMotionUpdateInterval = 1.0 / 100.0
    motion.startDeviceMotionUpdates(to: .main) { [weak self, weak active] data, _ in
      guard let self, let active, active === self.me,
        let a = data?.userAcceleration else { return }
      let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
      let now = Date()
      if magnitude > NearbyLink.bumpThreshold, now.timeIntervalSince(lastBump) > NearbyLink.bumpDebounce {
        lastBump = now
        emit("bump")
      }
    }
  }

  /// Invites one available device into one seeking link, if both exist.
  private func inviteNext() {
    guard let browser,
      let link = seeking.lazy.compactMap({ self.links[$0] })
        .first(where: { $0.pending == nil && $0.peer == nil })
    else { return }
    let taken = Set(links.values.flatMap { [$0.peer, $0.pending].compactMap { $0 } })
    available.removeAll { taken.contains($0) }
    guard !available.isEmpty else { return }
    let peer = available.removeFirst()
    link.pending = peer
    browser.invitePeer(peer, to: link.session, withContext: nil, timeout: 15)
  }

  // MARK: Discovery

  func browser(
    _ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
    withDiscoveryInfo info: [String: String]?
  ) {
    DispatchQueue.main.async {
      guard browser === self.browser, self.available.count < Self.maxLinks * 2,
        !self.available.contains(peerID) else { return }
      self.available.append(peerID)
      self.inviteNext()
    }
  }

  func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
    DispatchQueue.main.async {
      guard browser === self.browser else { return }
      self.available.removeAll { $0 == peerID }
    }
  }

  func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
    DispatchQueue.main.async {
      guard browser === self.browser else { return }
      self.emit("failed", ["link": -1])
    }
  }

  // MARK: Sessions

  private func linkId(for session: MCSession) -> Int? {
    links.first(where: { $0.value.session === session })?.key
  }

  func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
    DispatchQueue.main.async {
      guard let id = self.linkId(for: session), let link = self.links[id] else { return }
      switch state {
      case .connected where link.peer == nil && peerID == link.pending:
        link.peer = peerID
        link.pending = nil
        self.seeking.removeAll { $0 == id }
        self.emit("connected", ["link": id])
      case .connected:
        // A second device in one link's session: fail closed.
        self.seeking.removeAll { $0 == id }
        self.emit("failed", ["link": id])
        if let link = self.links.removeValue(forKey: id) { NearbySessions.close(link.session) }
      case .notConnected where peerID == link.peer:
        link.peer = nil
        self.emit("disconnected", ["link": id])
      case .notConnected where peerID == link.pending:
        // The invitation failed: try another device.
        link.pending = nil
        self.inviteNext()
      default:
        break
      }
    }
  }

  func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
    DispatchQueue.main.async {
      guard let id = self.linkId(for: session), self.links[id]?.peer == peerID,
        data.count <= NearbyLink.maxMessage
      else { return }
      self.emit("message", ["link": id, "data": FlutterStandardTypedData(bytes: data)])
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
