import CoreBluetooth
import CoreMotion
import Flutter
import UIKit

/// The Bluetooth LE transport on `cake.nearby.ble` (two devices) or `cake.nearby.ble.hub`, with
/// the same methods and events as the local network channels. The side that waits is the GATT
/// peripheral and the only one that advertises; the side that finds (initiator, hub) only scans.
/// Wire format, door and rotation live in NearbyBleCore.swift and match Android byte for byte.
/// All Core Bluetooth callbacks run on the main queue. Managers exist only during a session, so
/// the Bluetooth permission prompt appears when a Nearby screen starts, never at app launch.
final class NearbyBle {
  private let channel: FlutterMethodChannel
  private let hub: Bool
  private let motion = CMMotionManager()
  private let haptics = NearbyHaptics()
  private var session: BleEngine?
  private var lingering: BleEngine?
  private var pendingStart: FlutterResult?
  private var lastBump: TimeInterval = 0

  init(channel: FlutterMethodChannel, hub: Bool) {
    self.channel = channel
    self.hub = hub
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let id = hub ? (args?["link"] as? Int ?? -1) : 0
    let invalid = FlutterError(code: "invalid", message: nil, details: nil)
    switch call.method {
    case "start":
      let role = call.arguments as? String
      guard session == nil, pendingStart == nil, hub || role == "discover" || role == "advertise" else {
        return result(invalid)
      }
      lingering?.close()
      lingering = nil
      pendingStart = result
      // Weak: the engine owns this closure. Only the current session speaks to Dart.
      weak var engine: BleEngine?
      let events: BleEvents = { [weak self] name, link, data in
        guard let self, let engine, self.session === engine else { return }
        if name == "failed" {
          self.session = nil
          self.motion.stopDeviceMotionUpdates()
        }
        self.emit(name, link, data)
      }
      let created: BleEngine =
        hub || role == "discover"
        ? BleCentralEngine(hub: hub, events: events) : BlePeripheralEngine(events: events)
      engine = created
      session = created
      created.start { [weak self, weak created] error in
        guard let self, let created, self.session === created else { return }
        if let error {
          self.session = nil
          self.finishStart(FlutterError(code: error, message: "Bluetooth Nearby unavailable", details: nil))
        } else {
          self.startMotion()
          self.finishStart(nil)
        }
      }
      return
    case "stop":
      stop()
    case "seek":
      guard hub, id >= 0, let central = session as? BleCentralEngine, central.seek(id) else {
        return result(invalid)
      }
    case "close":
      (session as? BleCentralEngine)?.closeLink(id)
    case "send":
      let packet = hub ? args?["data"] : call.arguments
      guard let data = (packet as? FlutterStandardTypedData)?.data, let session, session.send(id, [UInt8](data))
      else { return result(FlutterError(code: "send", message: nil, details: nil)) }
    case "haptic":
      if let pattern = call.arguments as? String { haptics.play(pattern) }
    default:
      return result(FlutterMethodNotImplemented)
    }
    result(nil)
  }

  private func finishStart(_ error: FlutterError?) {
    let result = pendingStart
    pendingStart = nil
    result?(error)
  }

  private func stop() {
    if pendingStart != nil { finishStart(FlutterError(code: "cancelled", message: nil, details: nil)) }
    motion.stopDeviceMotionUpdates()
    guard let ending = session else { return }
    session = nil
    // Stored messages may still go out; it speaks to nobody now and the next start ends it.
    ending.stop()
    lingering = ending
  }

  private func emit(_ name: String, _ id: Int, _ data: Any?) {
    if hub {
      var args: [String: Any] = ["link": id]
      switch (name, data) {
      case ("rssi", let map as [String: Any]): args.merge(map) { a, _ in a }
      case ("failed", let code as String): args["code"] = code
      case (_, let bytes as [UInt8]): args["data"] = FlutterStandardTypedData(bytes: Data(bytes))
      default: break
      }
      channel.invokeMethod(name, arguments: args)
    } else if let bytes = data as? [UInt8] {
      channel.invokeMethod(name, arguments: FlutterStandardTypedData(bytes: Data(bytes)))
    } else {
      channel.invokeMethod(name, arguments: data)
    }
  }

  private func startMotion() {
    haptics.prepare()
    lastBump = 0
    motion.deviceMotionUpdateInterval = 0.01
    motion.startDeviceMotionUpdates(to: .main) { [weak self] sample, _ in
      guard let self, self.session != nil, let sample else { return }
      let a = sample.userAcceleration
      let g = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
      if g > NearbyLink.bumpThreshold && sample.timestamp - self.lastBump > NearbyLink.bumpDebounce {
        self.lastBump = sample.timestamp
        self.emit("bump", -1, nil)
      }
    }
  }
}

typealias BleEvents = (_ name: String, _ link: Int, _ data: Any?) -> Void

protocol BleEngine: AnyObject {
  /// Calls `done` once: nil when running, or an error code.
  func start(_ done: @escaping (String?) -> Void)
  func send(_ id: Int, _ data: [UInt8]) -> Bool
  /// Ends gracefully: stored messages may go out for a bounded time.
  func stop()
  /// Ends at once.
  func close()
}

private func nowMs() -> Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }

private func uuidBytes(_ uuid: CBUUID) -> [UInt8] { [UInt8](uuid.data) }

private func derived(_ service: CBUUID, _ label: String) -> CBUUID {
  CBUUID(data: Data(BleFraming.characteristic(service: uuidBytes(service), label: label)))
}

/// Codes for a Core Bluetooth state that is not powered on.
private func stateError(_ state: CBManagerState) -> String? {
  switch state {
  case .poweredOn: return nil
  case .unauthorized: return "bluetooth-permission"
  case .unsupported: return "bluetooth-unsupported"
  case .poweredOff: return "bluetooth-off"
  case .resetting: return "bluetooth-unavailable"
  default: return ""  // unknown: wait for the next update
  }
}

/// A repeating main-queue tick for a session.
private final class Ticker {
  private var timer: DispatchSourceTimer?
  func start(_ action: @escaping () -> Void) {
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now() + 0.25, repeating: 0.25)
    timer.setEventHandler(handler: action)
    timer.resume()
    self.timer = timer
  }
  func stop() {
    timer?.cancel()
    timer = nil
  }
}

// MARK: - Central: initiator and hub

/// Finds the waiting side by the shape of its advertisement (one 128-bit service, connectable, no
/// manufacturer or service data), confirms it by the derived characteristics, and holds the hub's
/// links as BleLink values whose connections BleRotation schedules. Never advertises.
final class BleCentralEngine: NSObject, BleEngine, CBCentralManagerDelegate, CBPeripheralDelegate {
  static let maxLinks = NearbyHub.maxLinks
  private static let candidateBackoffMs = 3000
  private static let candidateTries = 3
  private static let maxCandidates = 64
  private static let forgetCandidateMs = 10000
  private static let linkRssiMs = 1000, adRssiMs = 250

  private final class Candidate {
    let service: CBUUID
    let index: Int
    var peripheral: CBPeripheral
    var lastSeen = 0, lastFailure = Int.min / 2, lastRssi = Int.min / 2, failures = 0
    var attempting = false
    init(service: CBUUID, index: Int, peripheral: CBPeripheral) {
      self.service = service
      self.index = index
      self.peripheral = peripheral
    }
  }

  private final class Peer {
    let id: Int
    var link: BleLink
    var service: CBUUID?
    var inboxUUID: CBUUID?, outboxUUID: CBUUID?
    var peripheral: CBPeripheral?
    var candidate: Candidate?
    var connection: CBPeripheral?
    var inbox: CBCharacteristic?
    var attemptAt = 0, lastRssi = 0, lastAdRssi = Int.min / 2
    var physical = false, writing = false, rssiPending = false, closing = false, announced = false
    init(id: Int, link: BleLink) {
      self.id = id
      self.link = link
    }
  }

  private let hub: Bool
  private let events: BleEvents
  private var manager: CBCentralManager?
  private var startDone: ((String?) -> Void)?
  private let rotation = BleRotation()
  private var links: [Int: Peer] = [:]
  private var order: [Int] = []
  private var candidates: [CBUUID: Candidate] = [:]
  private var candidateOrder: [CBUUID] = []
  private var members: [CBUUID: Int] = [:]
  private var rejected = Set<CBUUID>()
  private var nextPeerIndex = 0
  private var scanning = false, stopping = false, closed = false, foreground = true
  private let ticker = Ticker()
  private var observers: [NSObjectProtocol] = []

  init(hub: Bool, events: @escaping BleEvents) {
    self.hub = hub
    self.events = events
  }

  func start(_ done: @escaping (String?) -> Void) {
    startDone = done
    manager = CBCentralManager(delegate: self, queue: .main)
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard !closed, central === manager else { return }
    let error = stateError(central.state)
    if let done = startDone {
      if error == "" { return }
      startDone = nil
      if let error {
        close()
        return done(error)
      }
      ticker.start { [weak self] in self?.tick() }
      let center = NotificationCenter.default
      observers = [
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) {
          [weak self] _ in self?.setForeground(false)
        },
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) {
          [weak self] _ in self?.setForeground(true)
        },
      ]
      startScan()
      if !hub { _ = seek(0) }
      return done(nil)
    }
    if let error, error != "" { fail(error) }
  }

  func seek(_ id: Int) -> Bool {
    let open = links.values.filter { !$0.closing }.count
    guard !closed, !stopping, id >= 0, links[id] == nil, open < Self.maxLinks else { return false }
    let peer = Peer(id: id, link: .makeCentral(token: freshToken(), resumable: hub))
    links[id] = peer
    order.append(id)
    rotation.seek(id, now: nowMs())
    plan()
    return true
  }

  func send(_ id: Int, _ data: [UInt8]) -> Bool {
    guard !closed, !stopping, let p = links[id], !p.closing, p.announced, p.link.enqueue(data) else { return false }
    pump(p)
    plan()
    return true
  }

  func closeLink(_ id: Int) {
    guard let p = links[id], !p.closing else { return }
    p.closing = true
    if !p.announced { return drop(p) }
    rotation.close(id, now: nowMs())
    finishIfDone(p)
    plan()
  }

  func stop() {
    guard !closed, !stopping else { return }
    stopping = true
    for p in ordered {
      if !p.announced {
        drop(p)
        continue
      }
      if !p.closing {
        p.closing = true
        rotation.close(p.id, now: nowMs())
      }
      finishIfDone(p)
    }
    if links.isEmpty { close() }
  }

  func close() {
    guard !closed else { return }
    closed = true
    ticker.stop()
    for o in observers { NotificationCenter.default.removeObserver(o) }
    observers = []
    stopScan()
    for p in links.values { teardown(p) }
    links.removeAll()
    order.removeAll()
    candidates.removeAll()
    candidateOrder.removeAll()
    manager?.delegate = nil
    manager = nil
    if let done = startDone {
      startDone = nil
      done("cancelled")
    }
  }

  private func fail(_ code: String) {
    guard !closed else { return }
    close()
    events("failed", -1, code)
  }

  private var ordered: [Peer] { order.compactMap { links[$0] } }

  private func freshToken() -> [UInt8] {
    var token = [UInt8](repeating: 0, count: BleFraming.tokenLength)
    if SecRandomCopyBytes(kSecRandomDefault, token.count, &token) != errSecSuccess {
      for i in token.indices { token[i] = UInt8.random(in: 0...255) }
    }
    return token
  }

  private func setForeground(_ value: Bool) {
    guard !closed, value != foreground else { return }
    foreground = value
    // Unfiltered scanning only while the Nearby screen is in front.
    if value { startScan() } else { stopScan() }
  }

  private func tick() {
    guard !closed else { return }
    let now = nowMs()
    for p in links.values where p.physical && !p.writing && !p.rssiPending && now - p.lastRssi >= Self.linkRssiMs {
      p.lastRssi = now
      p.rssiPending = true
      p.connection?.readRSSI()
    }
    for (key, c) in candidates where !c.attempting && now - c.lastSeen > Self.forgetCandidateMs {
      candidates[key] = nil
      candidateOrder.removeAll { $0 == key }
    }
    plan()
  }

  // MARK: scheduling

  private func plan() {
    guard !closed else { return }
    let now = nowMs()
    for p in links.values { rotation.status(p.id, pending: p.link.pendingOut, midRecord: p.link.midRecord) }
    for action in rotation.plan(now: now, freshCandidates: freshCount(now)) {
      switch action {
      case .connect(let id): if let p = links[id] { attempt(p, now) }
      case .disconnect(let id): if let p = links[id] { endConnection(p, now) }
      case .dead(let id): if let p = links[id] { dead(p) }
      case .drop(let id): if let p = links[id] { drop(p) }
      }
    }
    if stopping && links.isEmpty { close() }
  }

  private func fresh(_ c: Candidate, _ now: Int) -> Bool {
    !c.attempting && now - c.lastSeen <= BleRotation.seenMs && now - c.lastFailure >= Self.candidateBackoffMs
  }

  private func freshCount(_ now: Int) -> Int { candidates.values.filter { fresh($0, now) }.count }

  private func attempt(_ p: Peer, _ now: Int) {
    if !p.announced {
      guard let c = candidateOrder.lazy.compactMap({ self.candidates[$0] }).first(where: { self.fresh($0, now) })
      else { return rotation.failed(p.id, now: now, limit: false) }
      c.attempting = true
      p.candidate = c
      p.service = c.service
      p.peripheral = c.peripheral
      p.inboxUUID = derived(c.service, BleFraming.inboxLabel)
      p.outboxUUID = derived(c.service, BleFraming.outboxLabel)
    }
    guard let manager, let target = p.peripheral else { return rotation.failed(p.id, now: now, limit: false) }
    p.attemptAt = now
    p.physical = false
    p.writing = false
    p.rssiPending = false
    p.connection = target
    target.delegate = self
    manager.connect(target, options: nil)
  }

  private func endConnection(_ p: Peer, _ now: Int) {
    let attempting = rotation.state(p.id) == .seeking && p.candidate != nil
    teardown(p)
    if p.link.connected { p.link.connectionLost() }
    if attempting { candidateFailed(p, now, never: false) }
    rotation.lost(p.id, now: now)
    if p.closing && p.link.drained { drop(p) }
  }

  private func peer(_ peripheral: CBPeripheral) -> Peer? {
    links.values.first { $0.connection === peripheral }
  }

  // MARK: Core Bluetooth central

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard let p = peer(peripheral), let service = p.service else { return }
    peripheral.discoverServices([service])
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    guard let p = peer(peripheral) else { return }
    let limit = (error as? CBError)?.code == .connectionLimitReached
    connectionEnded(p, limit: limit)
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    guard let p = peer(peripheral) else { return }
    connectionEnded(p, limit: false)
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard let p = peer(peripheral) else { return }
    guard error == nil, let s = peripheral.services?.first(where: { $0.uuid == p.service }),
      let inbox = p.inboxUUID, let outbox = p.outboxUUID
    else { return notOurs(p) }
    peripheral.discoverCharacteristics([inbox, outbox], for: s)
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard let p = peer(peripheral), service.uuid == p.service else { return }
    let chars = service.characteristics ?? []
    guard error == nil,
      let inbox = chars.first(where: { $0.uuid == p.inboxUUID && $0.properties.contains(.write) }),
      let outbox = chars.first(where: { $0.uuid == p.outboxUUID && $0.properties.contains(.indicate) })
    else { return notOurs(p) }
    p.inbox = inbox
    peripheral.setNotifyValue(true, for: outbox)
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard let p = peer(peripheral), characteristic.uuid == p.outboxUUID else { return }
    guard error == nil, characteristic.isNotifying else { return cancel(p) }
    p.physical = true
    p.link.connectionStarted()
    pump(p)
  }

  func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let p = peer(peripheral), characteristic.uuid == p.inboxUUID, p.writing else { return }
    p.writing = false
    guard error == nil else { return cancel(p) }
    p.link.chunkSent()
    rotation.activity(p.id, now: nowMs())
    if p.closing && p.link.closeProduced && !p.link.inFlight { return drop(p) }
    finishIfDone(p)
    pump(p)
  }

  func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
    guard let p = peer(peripheral), characteristic.uuid == p.outboxUUID, error == nil,
      let value = characteristic.value
    else { return }
    incoming(p, [UInt8](value))
  }

  func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
    guard let p = peer(peripheral) else { return }
    p.rssiPending = false
    if error == nil && p.announced { rssi("link", p.id, -1, RSSI.intValue) }
    pump(p)
  }

  // The other phone's services changed (its app stopped, for example): this connection is stale.
  func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
    guard let p = peer(peripheral), invalidatedServices.contains(where: { $0.uuid == p.service }) else { return }
    cancel(p)
  }

  /// One write with response at a time; the next waits for didWriteValueFor.
  private func pump(_ p: Peer) {
    guard p.physical, !p.writing, !p.rssiPending, let connection = p.connection, let inbox = p.inbox else { return }
    // Never more than one ATT write: the with-response limit would allow a long (queued) write.
    let max = connection.maximumWriteValueLength(for: .withoutResponse)
    guard let chunk = p.link.nextChunk(max) else { return }
    p.writing = true
    connection.writeValue(Data(chunk), for: inbox, type: .withResponse)
  }

  private func incoming(_ p: Peer, _ chunk: [UInt8]) {
    let result: BleLink.Incoming
    do {
      result = try p.link.receive(chunk)
    } catch {
      return p.announced ? dead(p) : notOurs(p)
    }
    if result.rejected != 0 { return p.announced ? dead(p) : notOurs(p) }
    let now = nowMs()
    if result.ready {
      if !p.announced, let service = p.service {
        p.announced = true
        candidates[service] = nil
        candidateOrder.removeAll { $0 == service }
        p.candidate = nil
        members[service] = p.id
        rotation.connected(p.id, now: now, first: true)
        events("connected", p.id, nil)
      } else {
        rotation.connected(p.id, now: now, first: false)
      }
    }
    if !p.closing && !stopping {
      for frame in result.frames { events("message", p.id, frame) }
    }
    if result.activity { rotation.activity(p.id, now: now) }
    if result.closed { return dead(p) }
    finishIfDone(p)
    pump(p)
  }

  /// Ends this connection as a failure (a write error, a stale service): the same path as a drop.
  private func cancel(_ p: Peer) {
    connectionEnded(p, limit: false)
  }

  private func connectionEnded(_ p: Peer, limit: Bool) {
    let now = nowMs()
    let attempting = rotation.state(p.id) == .connecting
    teardown(p)
    if p.link.connected { p.link.connectionLost() }
    if attempting {
      if !p.announced { candidateFailed(p, now, never: false) }
      return rotation.failed(p.id, now: now, limit: limit)
    }
    if !p.link.resumable { return dead(p) }
    rotation.lost(p.id, now: now)
    if p.closing && p.link.drained { drop(p) }
  }

  private func notOurs(_ p: Peer) {
    if p.announced { return connectionEnded(p, limit: false) }
    let now = nowMs()
    teardown(p)
    if p.link.connected { p.link.connectionLost() }
    candidateFailed(p, now, never: true)
    rotation.failed(p.id, now: now, limit: false)
  }

  private func candidateFailed(_ p: Peer, _ now: Int, never: Bool) {
    let c = p.candidate
    p.candidate = nil
    p.service = nil
    p.peripheral = nil
    // A candidate that got our HELLO may have bound to its token: the next one gets a new token.
    p.link = .makeCentral(token: freshToken(), resumable: hub)
    guard let c else { return }
    c.attempting = false
    c.failures += 1
    c.lastFailure = now
    if never || c.failures >= Self.candidateTries {
      rejected.insert(c.service)
      candidates[c.service] = nil
      candidateOrder.removeAll { $0 == c.service }
    }
  }

  private func finishIfDone(_ p: Peer) {
    guard p.closing, links[p.id] === p, p.link.drained else { return }
    if p.physical && p.link.ready {
      if !p.link.closeProduced {
        p.link.queueClose()
        pump(p)
      }
    } else if rotation.state(p.id) != .connecting {
      drop(p)
    }
  }

  private func dead(_ p: Peer) {
    let report = p.announced && !p.closing && !stopping
    drop(p)
    if report { events("disconnected", p.id, nil) }
    if !hub && links.isEmpty { close() }
  }

  private func drop(_ p: Peer) {
    teardown(p)
    if let service = p.service, p.announced { rejected.insert(service) }
    p.candidate?.attempting = false
    links[p.id] = nil
    order.removeAll { $0 == p.id }
    rotation.remove(p.id)
    if stopping && links.isEmpty { close() }
  }

  private func teardown(_ p: Peer) {
    let connection = p.connection
    p.connection = nil
    p.inbox = nil
    p.physical = false
    p.writing = false
    p.rssiPending = false
    if let connection, let manager { manager.cancelPeripheralConnection(connection) }
  }

  // MARK: scanning

  private func startScan() {
    guard !scanning, !closed, foreground, let manager, manager.state == .poweredOn else { return }
    // No filter: the service is new each session, so there is nothing fixed to scan for.
    manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    scanning = true
  }

  private func stopScan() {
    guard scanning else { return }
    scanning = false
    manager?.stopScan()
  }

  /// One 128-bit service, connectable, no manufacturer or service data: the shape of a Nearby advertisement.
  static func shape(_ ad: [String: Any]) -> CBUUID? {
    guard (ad[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue == true,
      let uuids = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID], uuids.count == 1, uuids[0].data.count == 16,
      ad[CBAdvertisementDataManufacturerDataKey] == nil
    else { return nil }
    if let data = ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data], !data.isEmpty { return nil }
    return uuids[0]
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    guard !closed, let service = Self.shape(advertisementData) else { return }
    let now = nowMs()
    let level = RSSI.intValue
    if let member = members[service] {
      guard let p = links[member] else { return }
      if p.connection == nil { p.peripheral = peripheral }
      rotation.seen(p.id, now: now)
      // 127 means the reading is not available.
      if level != 127 && now - p.lastAdRssi >= Self.adRssiMs {
        p.lastAdRssi = now
        rssi("advertisement", p.id, -1, level)
      }
      return
    }
    if rejected.contains(service) { return }
    let c: Candidate
    if let known = candidates[service] {
      c = known
    } else {
      if candidates.count >= Self.maxCandidates { return }
      c = Candidate(service: service, index: nextPeerIndex, peripheral: peripheral)
      nextPeerIndex += 1
      candidates[service] = c
      candidateOrder.append(service)
    }
    if !c.attempting { c.peripheral = peripheral }
    c.lastSeen = now
    if level != 127 && now - c.lastRssi >= Self.adRssiMs {
      c.lastRssi = now
      rssi("advertisement", -1, c.index, level)
    }
    if links.values.contains(where: { !$0.announced && !$0.closing }) { plan() }
  }

  /// Telemetry only: advertisement and connection readings are different scales and stay apart.
  private func rssi(_ source: String, _ link: Int, _ peer: Int, _ value: Int) {
    var data: [String: Any] = ["source": source, "rssi": value]
    if peer >= 0 { data["peer"] = peer }
    events("rssi", link, data)
  }
}

// MARK: - Peripheral: responder and hub member

/// Advertises one fresh 128-bit service and nothing else, only while it waits. Connecting or
/// subscribing reserves nothing; the first central with a valid HELLO is the peer and advertising
/// stops. iOS gives a peripheral no way to disconnect a central: one that is turned away gets a
/// REJECT indication and its writes are refused, and the side that closes is the central.
final class BlePeripheralEngine: NSObject, BleEngine, CBPeripheralManagerDelegate {
  private static let lingerMs = 3000
  private static let closeFlushMs = 500

  private let events: BleEvents
  private let service = CBUUID(nsuuid: UUID())
  private lazy var inboxUUID = derived(service, BleFraming.inboxLabel)
  private lazy var outboxUUID = derived(service, BleFraming.outboxLabel)
  private var manager: CBPeripheralManager?
  private var outbox: CBMutableCharacteristic?
  private let link = BleLink.makePeripheral()
  private let gate = BleGate<UUID>()
  private var subscribed: [UUID: CBCentral] = [:]
  private var turnedAway = Set<UUID>()
  private var bound: CBCentral?
  private var pendingChunk: [UInt8]?
  private var startDone: ((String?) -> Void)?
  private var advertising = false, announced = false, stopping = false, closed = false, closing = false
  private var awaySince = -1, stopAt = 0
  private let ticker = Ticker()

  init(events: @escaping BleEvents) { self.events = events }

  func start(_ done: @escaping (String?) -> Void) {
    startDone = done
    manager = CBPeripheralManager(delegate: self, queue: .main)
  }

  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    guard !closed, peripheral === manager else { return }
    let error = stateError(peripheral.state)
    if startDone != nil {
      if error == "" { return }
      if let error { return finishStart(error) }
      // No encryption or authentication on either characteristic: no pairing prompt. The
      // Nearby pairing above gives the end-to-end encryption and the code comparison.
      let inbox = CBMutableCharacteristic(type: inboxUUID, properties: [.write], value: nil, permissions: [.writeable])
      let outbox = CBMutableCharacteristic(type: outboxUUID, properties: [.indicate], value: nil, permissions: [.readable])
      self.outbox = outbox
      let s = CBMutableService(type: service, primary: true)
      s.characteristics = [inbox, outbox]
      peripheral.add(s)
      return
    }
    if let error, error != "" { fail(error) }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
    guard !closed else { return }
    if error != nil { return finishStart("bluetooth-unavailable") }
    startAdvertising()
  }

  func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
    guard !closed else { return }
    if error != nil {
      advertising = false
      if startDone != nil { return finishStart("bluetooth-unavailable") }
      return fail("bluetooth-unavailable")
    }
    if startDone != nil {
      ticker.start { [weak self] in self?.tick() }
      finishStart(nil)
    }
  }

  private func finishStart(_ error: String?) {
    let done = startDone
    startDone = nil
    if error != nil { close() }
    done?(error)
  }

  func send(_ id: Int, _ data: [UInt8]) -> Bool {
    guard !closed, !stopping, announced, link.enqueue(data) else { return false }
    pump()
    return true
  }

  func stop() {
    guard !closed, !stopping else { return }
    stopping = true
    stopAdvertising()
    if bound != nil && link.ready {
      stopAt = nowMs() + Self.lingerMs
      finishIfDone()
    } else {
      close()
    }
  }

  func close() {
    guard !closed else { return }
    closed = true
    ticker.stop()
    stopAdvertising()
    manager?.removeAllServices()
    manager?.delegate = nil
    manager = nil
    bound = nil
    subscribed.removeAll()
    gate.clear()
    if let done = startDone {
      startDone = nil
      done("cancelled")
    }
  }

  private func fail(_ code: String) {
    guard !closed else { return }
    close()
    events("failed", -1, code)
  }

  private func tick() {
    guard !closed else { return }
    let now = nowMs()
    for central in gate.expired(now: now) { turnAway(central, BleFraming.rejectMalformed) }
    if awaySince >= 0 && now - awaySince >= BleRotation.memberWaitMs { dead() }
    else if stopping && now >= stopAt { close() }
  }

  private var wantsAdvertising: Bool { !stopping && bound == nil && (!announced || link.resumable) }

  private func startAdvertising() {
    guard !advertising, !closed, wantsAdvertising, let manager else { return }
    advertising = true
    // The service UUID and nothing else: no local name, no manufacturer data.
    manager.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service]])
  }

  private func stopAdvertising() {
    guard advertising else { return }
    advertising = false
    manager?.stopAdvertising()
  }

  // MARK: Core Bluetooth peripheral

  func peripheralManager(
    _ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic
  ) {
    guard !closed, characteristic.uuid == outboxUUID else { return }
    let id = central.identifier
    if turnedAway.contains(id) { return }
    if bound?.identifier != id && !gate.arrived(id, now: nowMs()) { return }
    subscribed[id] = central
  }

  // iOS reports a central that disconnects as one that unsubscribes.
  func peripheralManager(
    _ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic
  ) {
    guard !closed, characteristic.uuid == outboxUUID else { return }
    let id = central.identifier
    subscribed[id] = nil
    turnedAway.remove(id)
    gate.forget(id)
    if bound?.identifier == id { boundLost() }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
    peripheral.respond(to: request, withResult: .readNotPermitted)
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    guard let first = requests.first else { return }
    guard !closed else { return peripheral.respond(to: first, withResult: .unlikelyError) }
    let central = first.central
    let id = central.identifier
    // Every chunk is one ATT write; several requests at once are a long write, which we never send.
    guard requests.count == 1, first.characteristic.uuid == inboxUUID, first.offset == 0,
      let value = first.value, !value.isEmpty, !turnedAway.contains(id)
    else {
      // Never an authentication or encryption error: those make the other phone offer pairing.
      peripheral.respond(to: first, withResult: .requestNotSupported)
      if bound?.identifier != id { turnAway(id, BleFraming.rejectMalformed) }
      return
    }
    let chunk = [UInt8](value)
    if bound?.identifier == id && link.connected {
      let result: BleLink.Incoming
      do {
        result = try link.receive(chunk)
      } catch {
        peripheral.respond(to: first, withResult: .unlikelyError)
        return dead()
      }
      // The response says the chunk was taken in: the central sends the next one.
      peripheral.respond(to: first, withResult: .success)
      if !stopping { for frame in result.frames { events("message", 0, frame) } }
      if result.closed { return dead() }
      finishIfDone()
      pump()
      return
    }
    // Not the peer: its first record must be a complete, valid HELLO, and it must listen first.
    guard subscribed[id] != nil else {
      peripheral.respond(to: first, withResult: .requestNotSupported)
      return turnAway(id, BleFraming.rejectMalformed)
    }
    do {
      let hello = try gate.offer(id, chunk, now: nowMs())
      peripheral.respond(to: first, withResult: .success)
      if let hello { admit(central, hello) }
    } catch let error as BleFraming.ProtocolError {
      peripheral.respond(to: first, withResult: .success)
      turnAway(id, error.reason)
    } catch {
      peripheral.respond(to: first, withResult: .unlikelyError)
      turnAway(id, BleFraming.rejectMalformed)
    }
  }

  private func admit(_ central: CBCentral, _ hello: BleFraming.Hello) {
    let verdict = stopping ? BleFraming.rejectBusy : link.check(hello)
    guard verdict == BleLink.ok else { return turnAway(central.identifier, verdict) }
    if let old = bound, old.identifier != central.identifier {
      // The hub came back on a new connection before the old one ended. The old central is left
      // to its supervision timeout; nothing more is sent to it.
      turnedAway.insert(old.identifier)
    }
    bound = central
    pendingChunk = nil
    if link.connected { link.connectionLost() }
    link.connectionStarted()
    do { _ = try link.admit(hello) } catch { return dead() }
    awaySince = -1
    // Linked: a third phone can no longer find this one.
    stopAdvertising()
    manager?.setDesiredConnectionLatency(.low, for: central)
    if !announced {
      announced = true
      events("connected", 0, nil)
    }
    pump()
  }

  /// Indications to the peer, in order. updateValue false means the queue is full: the same
  /// chunk goes again on peripheralManagerIsReady(toUpdateSubscribers:).
  private func pump() {
    guard let central = bound, link.connected, subscribed[central.identifier] != nil,
      let manager, let outbox
    else { return }
    while true {
      if pendingChunk == nil { pendingChunk = link.nextChunk(central.maximumUpdateValueLength) }
      guard let chunk = pendingChunk else { return }
      guard manager.updateValue(Data(chunk), for: outbox, onSubscribedCentrals: [central]) else { return }
      pendingChunk = nil
      link.chunkSent()
      if stopping && link.closeProduced && !link.inFlight {
        // Let the queued indications leave before the service goes away.
        closing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.closeFlushMs)) { [weak self] in
          self?.close()
        }
        return
      }
    }
  }

  func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
    guard !closed, !closing else { return }
    pump()
  }

  private func finishIfDone() {
    if stopping && link.ready && link.drained && !link.closeProduced {
      link.queueClose()
      pump()
    }
  }

  private func boundLost() {
    bound = nil
    pendingChunk = nil
    if link.connected { link.connectionLost() }
    if stopping { return close() }
    if !link.resumable { return dead() }
    awaySince = nowMs()
    startAdvertising()
  }

  private func dead() {
    let report = announced && !stopping
    close()
    if report { events("disconnected", 0, nil) }
  }

  /// Tells a central it is not the peer (when it listens); its writes are refused from now on.
  private func turnAway(_ id: UUID, _ reason: UInt8) {
    gate.forget(id)
    turnedAway.insert(id)
    guard let central = subscribed[id], let manager, let outbox else { return }
    _ = manager.updateValue(
      Data(BleFraming.rejectRecord(reason == 0 ? BleFraming.rejectBusy : reason)), for: outbox,
      onSubscribedCentrals: [central])
  }
}
