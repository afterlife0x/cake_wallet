import CryptoKit
import Foundation

// Pure logic of the Bluetooth LE transport: the byte stream, virtual links, the peripheral's door
// and the hub's rotation. No CoreBluetooth or Flutter here, so a plain swiftc test checks it, and
// it mirrors the Android classes BleFraming, BleLink, BleGate and BleRotation byte for byte and
// decision for decision (both test suites check the same golden vectors and model figures).

/// The stream: records with a four-byte big-endian header (type in the top byte, body length in
/// the low 24 bits). A data record's body is a sequence number and the message (1 to 8192 bytes).
enum BleFraming {
  static let limit = 8192
  static let version: UInt8 = 1
  static let tokenLength = 16
  static let headerLength = 4
  static let minChunk = 20
  static let maxChunk = 512
  static let maxSeq = 0xFFFF_FFFF

  static let data: UInt8 = 0, hello: UInt8 = 1, welcome: UInt8 = 2, ack: UInt8 = 3, close: UInt8 = 4,
    reject: UInt8 = 5
  static let flagResumable: UInt8 = 1
  static let rejectBusy: UInt8 = 1, rejectVersion: UInt8 = 2, rejectMalformed: UInt8 = 3

  static let inboxLabel = "nearby-link/1 inbox"
  static let outboxLabel = "nearby-link/1 outbox"

  struct ProtocolError: Error {
    let reason: UInt8
    init(_ reason: UInt8 = BleFraming.rejectMalformed) { self.reason = reason }
  }

  struct Record {
    let type: UInt8
    let body: [UInt8]
  }

  struct Hello {
    let flags: UInt8
    let token: [UInt8]
    let next: Int
    var resumable: Bool { flags & BleFraming.flagResumable != 0 }
  }

  /// nil for a data record, otherwise the only body length the type allows.
  static func fixedLength(_ type: UInt8) -> Int? {
    switch type {
    case hello: return 2 + tokenLength + 4
    case welcome: return 1 + 4
    case ack: return 4
    case close: return 0
    case reject: return 1
    default: return nil
    }
  }

  static func validHeader(_ type: UInt8, _ length: Int) -> Bool {
    guard type <= reject else { return false }
    if let fixed = fixedLength(type) { return length == fixed }
    return length >= 5 && length <= 4 + limit
  }

  static func record(_ type: UInt8, _ body: [UInt8]) -> [UInt8] {
    precondition(validHeader(type, body.count), "record")
    var out = [UInt8]()
    out.reserveCapacity(headerLength + body.count)
    put32(&out, UInt32(type) << 24 | UInt32(body.count))
    out.append(contentsOf: body)
    return out
  }

  static func dataRecord(_ seq: Int, _ payload: [UInt8]) -> [UInt8] {
    precondition(!payload.isEmpty && payload.count <= limit, "payload")
    var body = [UInt8]()
    body.reserveCapacity(4 + payload.count)
    putSeq(&body, seq)
    body.append(contentsOf: payload)
    return record(data, body)
  }

  static func helloRecord(flags: UInt8, token: [UInt8], next: Int) -> [UInt8] {
    precondition(token.count == tokenLength && flags & ~flagResumable == 0, "hello")
    var body: [UInt8] = [version, flags]
    body.append(contentsOf: token)
    putSeq(&body, next)
    return record(hello, body)
  }

  static func welcomeRecord(next: Int) -> [UInt8] {
    var body: [UInt8] = [version]
    putSeq(&body, next)
    return record(welcome, body)
  }

  static func ackRecord(next: Int) -> [UInt8] {
    var body = [UInt8]()
    putSeq(&body, next)
    return record(ack, body)
  }

  static func closeRecord() -> [UInt8] { record(close, []) }

  static func rejectRecord(_ reason: UInt8) -> [UInt8] { record(reject, [reason]) }

  static func parseHello(_ r: Record) throws -> Hello {
    guard r.type == hello else { throw ProtocolError() }
    let b = r.body
    guard b[0] == version, b[1] & ~flagResumable == 0 else { throw ProtocolError(rejectVersion) }
    return Hello(flags: b[1], token: Array(b[2..<(2 + tokenLength)]), next: get32(b, 2 + tokenLength))
  }

  static func parseWelcome(_ r: Record) throws -> Int {
    guard r.type == welcome else { throw ProtocolError() }
    guard r.body[0] == version else { throw ProtocolError(rejectVersion) }
    return get32(r.body, 1)
  }

  static func parseAck(_ r: Record) -> Int { get32(r.body, 0) }
  static func dataSeq(_ r: Record) -> Int { get32(r.body, 0) }
  static func dataPayload(_ r: Record) -> [UInt8] { Array(r.body[4...]) }

  static func clampChunk(_ max: Int) -> Int { Swift.max(minChunk, Swift.min(maxChunk, max)) }

  /// Reassembles records from chunks cut anywhere. A bad header fails at once, before its body.
  final class Decoder {
    private let allowed: Int
    private var header = [UInt8]()
    private var type: UInt8 = 0
    private var body: [UInt8]?
    private var bodyLength = 0

    /// `allowed`: one bit per accepted type; every type by default.
    init(allowed: Int = 0x3F) { self.allowed = allowed }

    func feed(_ chunk: [UInt8]) throws -> [Record] {
      var out = [Record]()
      var i = 0
      while i < chunk.count {
        if body == nil {
          let n = Swift.min(headerLength - header.count, chunk.count - i)
          header.append(contentsOf: chunk[i..<(i + n)])
          i += n
          if header.count < headerLength { break }
          let value = UInt32(header[0]) << 24 | UInt32(header[1]) << 16 | UInt32(header[2]) << 8
            | UInt32(header[3])
          let t = UInt8(value >> 24)
          let length = Int(value & 0xFF_FFFF)
          guard t <= BleFraming.reject, allowed & (1 << Int(t)) != 0, validHeader(t, length) else {
            throw ProtocolError()
          }
          type = t
          bodyLength = length
          body = []
          body!.reserveCapacity(length)
        }
        let n = Swift.min(bodyLength - body!.count, chunk.count - i)
        body!.append(contentsOf: chunk[i..<(i + n)])
        i += n
        if body!.count == bodyLength {
          out.append(Record(type: type, body: body!))
          body = nil
          header.removeAll(keepingCapacity: true)
        }
      }
      return out
    }

    var midRecord: Bool { !header.isEmpty }

    func reset() {
      header.removeAll(keepingCapacity: true)
      body = nil
      bodyLength = 0
    }
  }

  /// The first 16 bytes of SHA-256(label ‖ service UUID bytes): a characteristic of that service.
  static func characteristic(service: [UInt8], label: String) -> [UInt8] {
    precondition(service.count == 16, "service")
    var sha = SHA256()
    sha.update(data: Array(label.utf8))
    sha.update(data: service)
    return Array(sha.finalize().prefix(16))
  }

  static func constantTimeEquals(_ a: [UInt8]?, _ b: [UInt8]?) -> Bool {
    guard let a, let b, a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in 0..<a.count { diff |= a[i] ^ b[i] }
    return diff == 0
  }

  static func put32(_ out: inout [UInt8], _ value: UInt32) {
    out.append(UInt8(value >> 24))
    out.append(UInt8(value >> 16 & 0xFF))
    out.append(UInt8(value >> 8 & 0xFF))
    out.append(UInt8(value & 0xFF))
  }

  static func putSeq(_ out: inout [UInt8], _ value: Int) {
    precondition(value >= 0 && value <= maxSeq, "u32")
    put32(&out, UInt32(value))
  }

  static func get32(_ b: [UInt8], _ at: Int) -> Int {
    Int(b[at]) << 24 | Int(b[at + 1]) << 16 | Int(b[at + 2]) << 8 | Int(b[at + 3])
  }
}

/// One virtual link: the ordered, reliable message stream between two devices, which outlives
/// the Bluetooth connections that carry it. Every message keeps its sequence number until the
/// other side acknowledges it; after a reconnection HELLO and WELCOME say where to resume and the
/// stored messages are resent byte for byte. One chunk is outstanding at a time.
final class BleLink {
  static let maxFrames = 128
  static let maxBytes = 512 * 1024
  static let ok: UInt8 = 0

  struct Incoming {
    var frames: [[UInt8]] = []
    var ready = false
    var closed = false
    var rejected: UInt8 = 0
    var activity = false
  }

  let central: Bool
  private(set) var token: [UInt8]?
  private(set) var resumable = false

  private var frames: [[UInt8]] = []
  private var bytes = 0
  private var ackedNext = 0, nextSeq = 0
  private var cursor = 0, sentNext = 0
  private(set) var rxNext = 0
  private var ackDue = false

  private(set) var connected = false, ready = false, everReady = false
  private var closeWanted = false
  private(set) var closeProduced = false, peerClosed = false
  private var control: [[UInt8]] = []
  private var current: [UInt8]?
  private var currentType: UInt8 = 0
  private var currentSeq = 0
  private var offset = 0
  private(set) var inFlight = false
  private let decoder = BleFraming.Decoder()

  static func makeCentral(token: [UInt8], resumable: Bool) -> BleLink {
    precondition(token.count == BleFraming.tokenLength, "token")
    let link = BleLink(central: true)
    link.token = token
    link.resumable = resumable
    return link
  }

  static func makePeripheral() -> BleLink { BleLink(central: false) }

  private init(central: Bool) { self.central = central }

  var bound: Bool { token != nil }
  var storedFrames: Int { frames.count }

  func enqueue(_ payload: [UInt8]) -> Bool {
    guard !payload.isEmpty, payload.count <= BleFraming.limit else { return false }
    guard !closeWanted, !peerClosed, nextSeq < BleFraming.maxSeq else { return false }
    guard frames.count < Self.maxFrames, bytes + payload.count <= Self.maxBytes else { return false }
    frames.append(payload)
    bytes += payload.count
    nextSeq += 1
    return true
  }

  func queueClose() { closeWanted = true }

  func connectionStarted() {
    reset()
    connected = true
    if central, let token {
      control.append(
        BleFraming.helloRecord(flags: resumable ? BleFraming.flagResumable : 0, token: token, next: rxNext))
    }
  }

  func connectionLost() {
    reset()
    connected = false
    cursor = ackedNext
  }

  private func reset() {
    ready = false
    decoder.reset()
    control.removeAll()
    current = nil
    offset = 0
    inFlight = false
    ackDue = false
    closeProduced = false
  }

  func check(_ hello: BleFraming.Hello) -> UInt8 {
    if central { return BleFraming.rejectMalformed }
    guard let token else { return hello.next == 0 ? Self.ok : BleFraming.rejectMalformed }
    if !BleFraming.constantTimeEquals(token, hello.token) || !resumable || !hello.resumable {
      return BleFraming.rejectBusy
    }
    if closeWanted || peerClosed { return BleFraming.rejectBusy }
    return hello.next >= ackedNext && hello.next <= sentNext ? Self.ok : BleFraming.rejectMalformed
  }

  func admit(_ hello: BleFraming.Hello) throws -> UInt8 {
    let verdict = check(hello)
    if verdict != Self.ok { return verdict }
    precondition(connected, "not connected")
    if token == nil {
      token = hello.token
      resumable = hello.resumable
    }
    try acknowledge(hello.next)
    cursor = hello.next
    ready = true
    everReady = true
    control.append(BleFraming.welcomeRecord(next: rxNext))
    return Self.ok
  }

  func nextChunk(_ max: Int) -> [UInt8]? {
    guard connected, !inFlight else { return nil }
    let limit = BleFraming.clampChunk(max)
    var out = [UInt8]()
    out.reserveCapacity(limit)
    while out.count < limit {
      if current == nil && !pick() { break }
      let record = current!
      let n = Swift.min(limit - out.count, record.count - offset)
      out.append(contentsOf: record[offset..<(offset + n)])
      offset += n
      if offset == record.count {
        if currentType == BleFraming.data { sentNext = Swift.max(sentNext, currentSeq + 1) }
        if currentType == BleFraming.close { closeProduced = true }
        current = nil
        offset = 0
      }
    }
    if out.isEmpty { return nil }
    inFlight = true
    return out
  }

  private func pick() -> Bool {
    if !control.isEmpty {
      let next = control.removeFirst()
      current = next
      currentType = next[0]
      return true
    }
    if !ready || closeProduced { return false }
    if ackDue {
      ackDue = false
      current = BleFraming.ackRecord(next: rxNext)
      currentType = BleFraming.ack
      return true
    }
    if cursor < nextSeq {
      currentSeq = cursor
      cursor += 1
      current = BleFraming.dataRecord(currentSeq, frames[currentSeq - ackedNext])
      currentType = BleFraming.data
      return true
    }
    if closeWanted {
      current = BleFraming.closeRecord()
      currentType = BleFraming.close
      return true
    }
    return false
  }

  func chunkSent() { inFlight = false }

  func receive(_ chunk: [UInt8]) throws -> Incoming {
    guard connected else { throw BleFraming.ProtocolError() }
    var incoming = Incoming()
    for record in try decoder.feed(chunk) {
      if peerClosed { throw BleFraming.ProtocolError() }
      switch record.type {
      case BleFraming.welcome:
        guard central, !ready else { throw BleFraming.ProtocolError() }
        let next = try BleFraming.parseWelcome(record)
        try acknowledge(next)
        cursor = next
        ready = true
        everReady = true
        incoming.ready = true
      case BleFraming.reject:
        guard central, !ready else { throw BleFraming.ProtocolError() }
        incoming.rejected = record.body[0] == 0 ? BleFraming.rejectMalformed : record.body[0]
        return incoming
      case BleFraming.data:
        guard ready else { throw BleFraming.ProtocolError() }
        guard BleFraming.dataSeq(record) == rxNext else { throw BleFraming.ProtocolError() }
        incoming.frames.append(BleFraming.dataPayload(record))
        rxNext += 1
        ackDue = true
        incoming.activity = true
      case BleFraming.ack:
        guard ready else { throw BleFraming.ProtocolError() }
        try acknowledge(BleFraming.parseAck(record))
        incoming.activity = true
      case BleFraming.close:
        guard ready else { throw BleFraming.ProtocolError() }
        peerClosed = true
        incoming.closed = true
      default:
        throw BleFraming.ProtocolError()
      }
    }
    return incoming
  }

  private func acknowledge(_ next: Int) throws {
    guard next >= ackedNext, next <= sentNext else { throw BleFraming.ProtocolError() }
    let count = next - ackedNext
    for i in 0..<count { bytes -= frames[i].count }
    frames.removeFirst(count)
    ackedNext = next
    if cursor < ackedNext { cursor = ackedNext }
  }

  var pendingOut: Bool {
    ackedNext < nextSeq || !control.isEmpty || ackDue || current != nil || inFlight
      || (closeWanted && !closeProduced)
  }

  var midRecord: Bool { current != nil || decoder.midRecord }

  var drained: Bool { ackedNext == nextSeq }
}

/// The peripheral's door: the slot goes to the first central whose very first record is a
/// complete, valid HELLO; one that is too slow (3 s) or sends anything else is turned away.
final class BleGate<K: Hashable> {
  static var firstRecordMs: Int { 3000 }
  static var maxWaiting: Int { 8 }

  private struct Entry {
    let decoder = BleFraming.Decoder(allowed: 1 << Int(BleFraming.hello))
    let deadline: Int
  }

  private var waitingPeers: [K: Entry] = [:]

  @discardableResult
  func arrived(_ peer: K, now: Int) -> Bool {
    if waitingPeers[peer] != nil { return true }
    if waitingPeers.count >= Self.maxWaiting { return false }
    waitingPeers[peer] = Entry(deadline: now + Self.firstRecordMs)
    return true
  }

  func offer(_ peer: K, _ chunk: [UInt8], now: Int) throws -> BleFraming.Hello? {
    guard arrived(peer, now: now), let entry = waitingPeers[peer] else {
      throw BleFraming.ProtocolError(BleFraming.rejectBusy)
    }
    do {
      if now >= entry.deadline { throw BleFraming.ProtocolError() }
      let records = try entry.decoder.feed(chunk)
      if records.isEmpty { return nil }
      if records.count != 1 || entry.decoder.midRecord { throw BleFraming.ProtocolError() }
      waitingPeers[peer] = nil
      return try BleFraming.parseHello(records[0])
    } catch {
      waitingPeers[peer] = nil
      throw error
    }
  }

  func expired(now: Int) -> [K] {
    let out = waitingPeers.filter { now >= $0.value.deadline }.map { $0.key }
    for peer in out { waitingPeers[peer] = nil }
    return out
  }

  func forget(_ peer: K) { waitingPeers[peer] = nil }
  func waiting(_ peer: K) -> Bool { waitingPeers[peer] != nil }
  var count: Int { waitingPeers.count }
  func clear() { waitingPeers.removeAll() }
}

/// Which of a central's virtual links hold a connection. While every link fits in the budget,
/// none rotates; beyond it, links that need the radio take the slots of idle (or long-busy) ones.
/// A member waiting for its turn is never counted as unreachable. Mirrors BleRotation.java.
final class BleRotation {
  static let budgetLimit = 6
  static let minBudget = 2
  static let lingerMs = 800
  static let sliceMs = 8000
  static let pollMinMs = 2000, pollMaxMs = 10000
  static let overdueMs = 20000
  static let unreachableMs = 20000
  static let connectTimeoutMs = 8000
  static let retryMs = 1000
  static let seenMs = 3000
  static let drainMs = 30000
  static let maxStepMs = 1000
  static let memberWaitMs = 45000

  enum State { case seeking, away, connecting, connected, disconnecting }

  enum Action: Equatable, CustomStringConvertible {
    case connect(Int), disconnect(Int), dead(Int), drop(Int)
    var description: String {
      switch self {
      case .connect(let id): return "CONNECT:\(id)"
      case .disconnect(let id): return "DISCONNECT:\(id)"
      case .dead(let id): return "DEAD:\(id)"
      case .drop(let id): return "DROP:\(id)"
      }
    }
  }

  private final class Slot {
    let id: Int
    var state = State.seeking
    var member = false, pinned = false, closing = false, pending = false, midRecord = false,
      visitData = false
    var since = 0, lastActivity = 0, visitEnd = 0, closedAt = 0
    var lastSeen = Int.min / 2, lastFailure = Int.min / 2
    var pollDelay = BleRotation.pollMinMs, unreachable = 0
    var priority = 0
    init(id: Int) { self.id = id }
  }

  private var order: [Int] = []
  private var slots: [Int: Slot] = [:]
  private(set) var budget = BleRotation.budgetLimit
  private var lastPlan: Int?

  var count: Int { slots.count }
  var rotating: Bool { slots.count > budget }
  func contains(_ id: Int) -> Bool { slots[id] != nil }
  func state(_ id: Int) -> State? { slots[id]?.state }
  func unreachable(_ id: Int) -> Int { slots[id]?.unreachable ?? 0 }

  private var ordered: [Slot] { order.compactMap { slots[$0] } }

  func seek(_ id: Int, now: Int) {
    precondition(slots[id] == nil, "link")
    let s = Slot(id: id)
    s.since = now
    slots[id] = s
    order.append(id)
    for other in slots.values { other.pinned = false }
  }

  func seen(_ id: Int, now: Int) { slots[id]?.lastSeen = now }

  func connected(_ id: Int, now: Int, first: Bool) {
    guard let s = slots[id] else { return }
    s.state = .connected
    s.member = true
    s.since = now
    s.lastActivity = now
    s.lastSeen = now
    s.visitData = false
    s.unreachable = 0
    if first {
      for other in slots.values { other.pinned = false }
      s.pinned = true
    }
  }

  func failed(_ id: Int, now: Int, limit: Bool) {
    guard let s = slots[id], s.state == .connecting else { return }
    s.state = s.member ? .away : .seeking
    s.since = now
    if limit {
      budget = max(Self.minBudget, min(budget, active()))
    } else {
      s.lastFailure = now
    }
  }

  func lost(_ id: Int, now: Int) {
    guard let s = slots[id] else { return }
    if s.state == .connecting {
      failed(id, now: now, limit: false)
      return
    }
    guard s.state == .connected || s.state == .disconnecting else { return }
    s.state = .away
    s.since = now
    s.visitEnd = now
    s.pollDelay = s.visitData ? Self.pollMinMs : min(Self.pollMaxMs, s.pollDelay * 2)
    s.midRecord = false
  }

  func activity(_ id: Int, now: Int) {
    guard let s = slots[id] else { return }
    s.lastActivity = now
    s.visitData = true
  }

  func status(_ id: Int, pending: Bool, midRecord: Bool) {
    guard let s = slots[id] else { return }
    s.pending = pending
    s.midRecord = midRecord
  }

  func close(_ id: Int, now: Int) {
    guard let s = slots[id], !s.closing else { return }
    s.closing = true
    s.closedAt = now
    s.pinned = false
  }

  func remove(_ id: Int) {
    slots[id] = nil
    order.removeAll { $0 == id }
  }

  private func active() -> Int {
    slots.values.filter { $0.state == .connecting || $0.state == .connected || $0.state == .disconnecting }
      .count
  }

  func plan(now: Int, freshCandidates: Int) -> [Action] {
    var out = [Action]()
    let step = lastPlan.map { max(0, min(Self.maxStepMs, now - $0)) } ?? 0
    lastPlan = now
    let persistent = slots.count <= budget

    for s in ordered {
      if s.state == .connecting && now - s.since >= Self.connectTimeoutMs {
        out.append(.disconnect(s.id))
        failed(s.id, now: now, limit: false)
      }
      if s.closing && now - s.closedAt >= Self.drainMs {
        if s.state != .away && s.state != .seeking { out.append(.disconnect(s.id)) }
        out.append(.drop(s.id))
        remove(s.id)
        continue
      }
      if !s.member { continue }
      let wants = s.state == .away && Self.wants(s, now, persistent)
      let blocked =
        s.state == .connecting
        || (wants && (now - s.lastSeen > Self.seenMs || now - s.lastFailure < Self.retryMs))
      if blocked { s.unreachable += step }
      if s.unreachable >= Self.unreachableMs {
        if s.state != .away { out.append(.disconnect(s.id)) }
        out.append(s.closing ? .drop(s.id) : .dead(s.id))
        remove(s.id)
      }
    }

    var wanting = [Slot]()
    for s in ordered {
      if s.state == .seeking {
        if !s.closing {
          s.priority = 1
          wanting.append(s)
        }
      } else if s.state == .away && s.member && Self.wants(s, now, persistent)
        && now - s.lastSeen <= Self.seenMs && now - s.lastFailure >= Self.retryMs
      {
        s.priority = Self.priority(s, now)
        wanting.append(s)
      }
    }
    // Stable, like List.sort in Java: equal priorities keep the oldest visit first, then order.
    wanting = wanting.enumerated().sorted { a, b in
      if a.element.priority != b.element.priority { return a.element.priority < b.element.priority }
      if a.element.visitEnd != b.element.visitEnd { return a.element.visitEnd < b.element.visitEnd }
      return a.offset < b.offset
    }.map { $0.element }

    var activeCount = active()
    var freeing = slots.values.filter { $0.state == .disconnecting }.count
    var seekers = 0
    for s in wanting {
      if s.state == .seeking && seekers >= freshCandidates { continue }
      if activeCount < budget {
        out.append(.connect(s.id))
        s.state = .connecting
        s.since = now
        activeCount += 1
        if !s.member { seekers += 1 }
        continue
      }
      if s.priority > 3 { continue }
      if freeing > 0 {
        freeing -= 1
        if !s.member { seekers += 1 }
        continue
      }
      if let victim = victim(now, preempt: s.priority <= 2) {
        out.append(.disconnect(victim.id))
        victim.state = .disconnecting
        victim.since = now
        if !s.member { seekers += 1 }
      }
    }
    return out
  }

  private static func wants(_ s: Slot, _ now: Int, _ persistent: Bool) -> Bool {
    if s.closing { return s.pending }
    return persistent || s.pinned || s.pending || now - s.visitEnd >= s.pollDelay
  }

  private static func priority(_ s: Slot, _ now: Int) -> Int {
    if s.closing { return 0 }
    if s.pinned { return 1 }
    if s.pending || now - s.visitEnd >= overdueMs { return 2 }
    if now - s.visitEnd >= s.pollDelay { return 3 }
    return 4
  }

  private func victim(_ now: Int, preempt: Bool) -> Slot? {
    var best: Slot?
    var bestRank = Int.max
    var bestKey = Int.max
    for s in ordered {
      if s.state != .connected || s.pinned || s.midRecord { continue }
      let rank: Int
      let key: Int
      if !s.pending && now - s.lastActivity >= Self.lingerMs {
        rank = 0
        key = s.lastActivity
      } else if preempt && now - s.since >= Self.sliceMs {
        rank = 1
        key = s.since
      } else {
        continue
      }
      if rank < bestRank || (rank == bestRank && key < bestKey) {
        best = s
        bestRank = rank
        bestKey = key
      }
    }
    return best
  }
}
