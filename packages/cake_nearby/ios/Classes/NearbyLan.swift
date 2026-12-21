import CoreMotion
import Flutter
import Network
import UIKit

/// DNS-SD and framed TCP for the Android-compatible channel. All network
/// callbacks run on the main queue. A stopped generation cannot emit again.
final class NearbyLan {
  private static let service = "_cake-link-v1._tcp"
  private let channel: FlutterMethodChannel
  private let hub: Bool
  private let motion = CMMotionManager()
  private let haptics = NearbyHaptics()
  private var browser: NWBrowser?
  private var listener: NWListener?
  private var links: [Int: NWConnection] = [:]
  private var seeking: [Int] = []
  private var available: [NWEndpoint] = []
  private var used = Set<NWEndpoint>()
  private var generation = 0
  private var lastBump: TimeInterval = 0

  init(channel: FlutterMethodChannel, hub: Bool) {
    self.channel = channel
    self.hub = hub
  }

  private func parameters() -> NWParameters {
    let params = NWParameters.tcp
    params.includePeerToPeer = true
    params.prohibitedInterfaceTypes = [.cellular]
    // A peer that leaves (out of range, Wi-Fi drop, power off) sends no FIN.
    // Without probes this side would wait for the session's two-minute
    // deadline; with them the link fails in about 11 seconds. The Android
    // transport sets the same values.
    if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
      tcp.enableKeepalive = true
      tcp.keepaliveIdle = 5
      tcp.keepaliveInterval = 2
      tcp.keepaliveCount = 3
    }
    return params
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let id = hub ? (args?["link"] as? Int ?? -1) : 0
    let invalid = FlutterError(code: "invalid", message: nil, details: nil)
    switch call.method {
    case "start":
      let role = call.arguments as? String
      guard listener == nil, browser == nil, links.isEmpty,
        hub || role == "discover" || role == "advertise" else { return result(invalid) }
      do { try start(discovering: hub || role == "discover") }
      catch { stop(); return result(FlutterError(code: "unavailable", message: nil, details: nil)) }
    case "seek":
      guard hub, browser != nil, id >= 0, links[id] == nil, !seeking.contains(id),
        links.count + seeking.count < NearbyHub.maxLinks else { return result(invalid) }
      seeking.append(id)
      match()
    case "close":
      seeking.removeAll { $0 == id }
      links.removeValue(forKey: id)?.cancel()
    case "stop":
      stop()
    case "send":
      let packet = hub ? args?["data"] : call.arguments
      guard let data = (packet as? FlutterStandardTypedData)?.data,
        !data.isEmpty, data.count <= NearbyLink.maxMessage,
        let link = links[id], link.state == .ready else { return result(invalid) }
      var size = UInt32(data.count).bigEndian
      var frame = withUnsafeBytes(of: &size) { Data($0) }
      frame.append(data)
      link.send(content: frame, completion: .contentProcessed { error in
        if error != nil { result(FlutterError(code: "send", message: nil, details: nil)) }
        else { result(nil) }
      })
      return
    case "haptic":
      if let pattern = call.arguments as? String { haptics.play(pattern) }
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private func emit(_ name: String, _ id: Int, _ data: Data? = nil) {
    let typed = data.map { FlutterStandardTypedData(bytes: $0) }
    if hub {
      var args: [String: Any] = ["link": id]
      args["data"] = typed
      channel.invokeMethod(name, arguments: args)
    } else {
      channel.invokeMethod(name, arguments: typed)
    }
  }

  private func start(discovering: Bool) throws {
    generation += 1
    let active = generation
    if discovering {
      if !hub { seeking.append(0) }
      let browser = NWBrowser(for: .bonjour(type: Self.service, domain: nil), using: parameters())
      self.browser = browser
      browser.stateUpdateHandler = { [weak self] state in
        guard let self, active == self.generation else { return }
        if case .failed = state { self.failed() }
      }
      browser.browseResultsChangedHandler = { [weak self] results, _ in
        guard let self, active == self.generation else { return }
        let visible = Set(results.map { $0.endpoint })
        self.available.removeAll { !visible.contains($0) }
        self.used.formIntersection(visible)
        for endpoint in visible where !self.used.contains(endpoint) && !self.available.contains(endpoint) {
          if self.available.count == 64 { break }
          self.available.append(endpoint)
        }
        self.match()
      }
      browser.start(queue: .main)
    } else {
      let listener = try NWListener(using: parameters())
      self.listener = listener
      listener.service = .init(name: UUID().uuidString, type: Self.service)
      listener.stateUpdateHandler = { [weak self] state in
        guard let self, active == self.generation else { return }
        if case .failed = state { self.failed() }
      }
      listener.newConnectionHandler = { [weak self] link in
        guard let self, active == self.generation, self.links.isEmpty, self.listener != nil else {
          link.cancel()
          return
        }
        self.listener?.cancel()
        self.listener = nil
        self.open(link, id: 0)
      }
      listener.start(queue: .main)
    }
    haptics.prepare()
    lastBump = 0
    motion.deviceMotionUpdateInterval = 0.01
    motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
      guard let self, active == self.generation, let sample else { return }
      let a = sample.userAcceleration
      let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
      if g > NearbyLink.bumpThreshold && sample.timestamp - self.lastBump > NearbyLink.bumpDebounce {
        self.lastBump = sample.timestamp
        self.emit("bump", -1)
      }
    }
  }

  private func match() {
    while !seeking.isEmpty && !available.isEmpty {
      let endpoint = available.removeFirst()
      used.insert(endpoint)
      open(NWConnection(to: endpoint, using: parameters()), id: seeking.removeFirst())
    }
  }

  private func open(_ link: NWConnection, id: Int) {
    links[id] = link
    link.stateUpdateHandler = { [weak self, weak link] state in
      guard let self, let link, self.links[id] === link else { return }
      switch state {
      case .ready:
        self.emit("connected", id)
        self.receive(link, id: id)
      case .failed, .cancelled: self.disconnect(id)
      default: break
      }
    }
    link.start(queue: .main)
  }

  private func receive(_ link: NWConnection, id: Int, body: Int? = nil) {
    let count = body ?? 4
    link.receive(minimumIncompleteLength: count, maximumLength: count) {
      [weak self, weak link] data, _, done, error in
      guard let self, let link, self.links[id] === link else { return }
      guard let data, data.count == count else { return self.disconnect(id) }
      if body == nil {
        let size = data.reduce(0) { ($0 << 8) | Int($1) }
        guard size > 0, size <= NearbyLink.maxMessage, !done, error == nil else {
          return self.disconnect(id)
        }
        self.receive(link, id: id, body: size)
      } else {
        self.emit("message", id, data)
        if done || error != nil { self.disconnect(id) }
        else { self.receive(link, id: id) }
      }
    }
  }

  private func disconnect(_ id: Int) {
    links.removeValue(forKey: id)?.cancel()
    emit("disconnected", id)
  }

  private func failed() {
    stop()
    emit("failed", -1)
  }

  private func stop() {
    generation += 1
    motion.stopDeviceMotionUpdates()
    browser?.cancel()
    browser = nil
    listener?.cancel()
    listener = nil
    for link in links.values { link.cancel() }
    links.removeAll()
    seeking.removeAll()
    available.removeAll()
    used.removeAll()
  }
}
