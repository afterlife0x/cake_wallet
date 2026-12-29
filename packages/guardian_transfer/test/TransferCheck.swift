// Input/output are synthetic CakeShare values of both formats, encoded for the test pipe.
import CryptoKit
import Foundation

@main
struct TransferCheck {
  static func mustReject(_ operation: () throws -> Void) {
    do { try operation() } catch { return }
    fatalError("Accepted invalid transfer")
  }

  @available(macOS 14, *)
  static func roundTrip(_ share: Data, other: Data) throws -> Data {
    let id = try Transfer.setID(share)
    let label = other[0] == 1 ? 6..<(other.count - 64) : 22..<(other.count - 129)
    let expected: [String: Any] = [
      "label": String(decoding: other[label], as: UTF8.self),
      "threshold": Int(other[2]), "total": Int(other[3]), "indexes": [Int(other[1])],
    ]
    try Transfer.validateRecovery(share, alongside: expected)
    mustReject { try Transfer.validateRecovery(other, alongside: expected) }
    var wrongSet = expected
    wrongSet["label"] = "another set"
    mustReject { try Transfer.validateRecovery(share, alongside: wrongSet) }
    let guardian = P256.KeyAgreement.PrivateKey()
    let replacementPhone = P256.KeyAgreement.PrivateKey()
    let offer = Transfer.newOffer()
    let invitation = try Transfer.response(to: offer, key: guardian.publicKey)
    let request = Transfer.request(replacementPhone.publicKey, .recovery)
    // An existing v1 vault has no outgoing records.
    var sender = try JSONDecoder().decode(Vault.self, from: Data(#"{"pending":{},"held":{}}"#.utf8))
    mustReject { _ = try sender.send(share, to: invitation, expectedOffer: Transfer.newOffer()) }
    mustReject {
      _ = try sender.send(
        share, to: invitation, expectedOffer: offer, now: Date().addingTimeInterval(Vault.lifetime))
    }
    mustReject { _ = try sender.send(share, to: request, expectedOffer: offer) }
    let sent = try sender.send(share, to: invitation, expectedOffer: offer)
    sender = try JSONDecoder().decode(Vault.self, from: JSONEncoder().encode(sender))
    precondition(sender.envelope(for: offer, proof: sent.proof) == sent.envelope)
    precondition(sender.envelope(for: offer, proof: "wrong") == nil)
    precondition(sender.envelope(for: Transfer.newOffer(), proof: sent.proof) == nil)
    precondition(sender.envelope(for: offer, proof: sent.proof, now: Date().addingTimeInterval(Vault.lifetime + 1)) == nil)
    let retry = try sender.send(share, to: invitation, expectedOffer: offer)
    precondition(retry.envelope == sent.envelope && retry.proof == sent.proof)
    mustReject { _ = try sender.send(other, to: invitation, expectedOffer: offer) }
    let otherResponse = try Transfer.response(to: offer, key: replacementPhone.publicKey)
    mustReject { _ = try sender.send(share, to: otherResponse, expectedOffer: offer) }
    let deposit = sent.envelope
    let opened = try Transfer.open(
      deposit, key: guardian, purpose: .deposit, requestText: invitation)
    let unrelated = try Transfer.response(to: Transfer.newOffer(), key: guardian.publicKey)
    mustReject {
      _ = try Transfer.open(deposit, key: guardian, purpose: .deposit, requestText: unrelated)
    }
    let legacy = Transfer.request(guardian.publicKey, .deposit)
    let oldEnvelope = try Transfer.seal(share, to: legacy, purpose: .deposit)
    let oldPayload = try Transfer.open(oldEnvelope, key: guardian, purpose: .deposit)
    precondition(oldPayload == share)
    let receipt = Transfer.packet("receipt", Data(opened.prefix(32)))
    precondition(
      Transfer.digest(Data(receipt.utf8)) == sent.proof && Data(opened.dropFirst(32)) == share)
    let requestID = Transfer.digest(Data(invitation.utf8))
    var vault = Vault()
    vault.pending[requestID] = Pending(wrappedKey: Data(), created: Date(), request: invitation)
    precondition(vault.activeSetup()?["reply"] as? String == invitation)
    let secondReply = try Transfer.response(to: Transfer.newOffer(), key: guardian.publicKey)
    let secondID = Transfer.digest(Data(secondReply.utf8))
    vault.pending[secondID] = Pending(wrappedKey: Data(), created: Date(), request: secondReply)
    precondition(vault.activeSetup()?["choose"] as? Bool == true)
    vault.pending.removeValue(forKey: secondID)
    vault.activeReplyID = requestID
    vault.waitingForDelivery = false
    let resumed = try JSONDecoder().decode(Vault.self, from: JSONEncoder().encode(vault))
    precondition(resumed.activeSetup()?["waiting"] as? Bool == false)
    precondition(resumed.activeSetup(now: Date().addingTimeInterval(Vault.lifetime + 1)) == nil)
    vault.activeReplyID = ""
    precondition(vault.activeSetup() == nil)
    try vault.accept(id: id, requestID: requestID, name: "Synthetic", envelope: deposit)
    precondition(vault.held[id]?.importedAt != nil && vault.activeSetup() == nil)
    // Simulate reloading the durable transaction.
    vault = try JSONDecoder().decode(Vault.self, from: JSONEncoder().encode(vault))
    precondition(vault.held[id]?.envelope == deposit && vault.pending.isEmpty)
    let held = vault.held[id]!
    let reloaded = try Transfer.open(
      held.envelope, key: guardian, purpose: .deposit, requestText: held.request)
    precondition(reloaded == opened)
    mustReject { try vault.accept(id: id, requestID: requestID, name: "Replay", envelope: deposit) }
    vault.pending["other"] = Pending(wrappedKey: Data(), created: Date())
    mustReject {
      try vault.accept(id: id, requestID: "other", name: "Duplicate set", envelope: deposit)
    }
    precondition(vault.pending["other"] != nil && vault.held[id]?.name == "Synthetic")
    let reply = try Transfer.seal(Data(opened.dropFirst(32)), to: request, purpose: .recovery)
    mustReject { _ = try Transfer.open(reply, key: guardian, purpose: .recovery) }
    mustReject { _ = try Transfer.open(reply, key: replacementPhone, purpose: .deposit) }
    var altered = try Transfer.parse(reply, "recovery-reply")
    altered[altered.count - 1] ^= 1
    mustReject {
      _ = try Transfer.open(
        Transfer.packet("recovery-reply", altered),
        key: replacementPhone, purpose: .recovery)
    }
    for index in share.indices {
      var badShare = share
      badShare[index] ^= 1
      mustReject { _ = try Transfer.setID(badShare) }
      mustReject { _ = try Transfer.setID(share.prefix(index)) }
    }
    var longer = share
    longer.insert(0, at: share.count - 32)
    mustReject { _ = try Transfer.setID(longer) }
    for format: UInt8 in [0, 3] {
      // An unknown format with the right checksum.
      var unknown = share
      unknown[0] = format
      let end = share.count - 32
      let checked = share[0] == 1 ? unknown[..<4] + unknown[6..<end] : unknown[..<end]
      unknown.replaceSubrange(end..., with: Data(SHA256.hash(data: checked)))
      mustReject { _ = try Transfer.setID(unknown) }
    }
    return try Transfer.open(reply, key: replacementPhone, purpose: .recovery)
  }
  static func main() throws {
    guard #available(macOS 14, *) else { throw TransferError.unavailable }
    var shares = [Data]()
    while let line = readLine() {
      guard let share = Data(base64Encoded: line) else { throw TransferError.invalid }
      shares.append(share)
    }
    guard shares.count > 1 else { throw TransferError.invalid }
    for (index, share) in shares.enumerated() {
      print(try roundTrip(share, other: shares[(index + 1) % shares.count]).base64EncodedString())
    }
  }
}
