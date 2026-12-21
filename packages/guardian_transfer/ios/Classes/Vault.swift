import CryptoKit
import Foundation

struct Held: Codable {
  let name: String
  let wrappedKey: Data
  let envelope: String
  var request: String? = nil
  var importedAt: Date? = nil
}

struct Pending: Codable {
  let wrappedKey: Data
  let created: Date
  var request: String? = nil
}

struct Outgoing: Codable {
  let created: Date
  let shareDigest: String
  let envelope: String
  let proof: String
  var recipientID: String? = nil
}

struct Vault: Codable {
  static let lifetime: TimeInterval = 30 * 86400
  var pending = [String: Pending]()
  var held = [String: Held]()
  // Optional for vaults created before send retries were recorded.
  private var outgoing: [String: Outgoing]?

  // nil denotes a vault from before resumable setup. An empty ID is an explicit pause.
  var activeReplyID: String?
  var waitingForDelivery: Bool?

  @available(iOS 17, macOS 14, *)
  func activeSetup(now: Date = Date()) -> [String: Any]? {
    let entry: Pending?
    if let activeReplyID { entry = pending[activeReplyID] }
    else {
      let candidates = pending.values.filter {
        now.timeIntervalSince($0.created) <= Self.lifetime &&
          $0.request?.hasPrefix("cake-guardian.1.custody-key.") == true
      }
      if candidates.count > 1 { return ["choose": true] }
      entry = candidates.first
    }
    guard let entry, now.timeIntervalSince(entry.created) <= Self.lifetime,
      let request = entry.request, (try? Transfer.readResponse(request)) != nil else { return nil }
    return ["reply": request, "waiting": waitingForDelivery ?? true]
  }

  init() {}

  @available(iOS 17, macOS 14, *)
  mutating func send(
    _ share: Data, to invitation: String, expectedOffer: String,
    now: Date = Date()
  ) throws -> Outgoing {
    _ = try Transfer.setID(share)
    try Transfer.validateOffer(expectedOffer, now: now)
    guard try Transfer.readResponse(invitation).offer == expectedOffer else {
      throw TransferError.invalid
    }
    let id = Transfer.digest(Data(expectedOffer.utf8))
    let recipientID = Transfer.digest(Data(invitation.utf8))
    let shareDigest = Transfer.digest(share)
    var records = (outgoing ?? [:]).filter {
      now.timeIntervalSince($0.value.created) <= Self.lifetime
    }
    if let previous = records[id] {
      guard previous.shareDigest == shareDigest,
        previous.recipientID == recipientID
      else { throw TransferError.duplicate }
      return previous
    }
    guard records.count < 2048 else { throw TransferError.unavailable }
    let receipt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    let envelope = try Transfer.seal(receipt + share, to: invitation, purpose: .deposit)
    let record = Outgoing(
      created: now, shareDigest: shareDigest, envelope: envelope,
      proof: Transfer.digest(Data(Transfer.packet("receipt", receipt).utf8)),
      recipientID: recipientID)
    records[id] = record
    outgoing = records
    return record
  }

  @available(iOS 17, macOS 14, *)
  func envelope(for offer: String, proof: String, now: Date = Date()) -> String? {
    guard let record = outgoing?[Transfer.digest(Data(offer.utf8))],
      record.proof == proof, now.timeIntervalSince(record.created) <= Self.lifetime
    else { return nil }
    return record.envelope
  }

  mutating func accept(id: String, requestID: String, name: String, envelope: String) throws {
    guard let invitation = pending[requestID] else { throw TransferError.invalid }
    guard held[id] == nil else { throw TransferError.duplicate }
    held[id] = Held(
      name: name, wrappedKey: invitation.wrappedKey, envelope: envelope, request: invitation.request, importedAt: Date()
    )
    pending.removeValue(forKey: requestID)
    if activeReplyID == requestID { activeReplyID = ""; waitingForDelivery = nil }
  }
}
