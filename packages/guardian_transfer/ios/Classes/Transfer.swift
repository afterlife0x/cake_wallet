import CryptoKit
import Foundation

enum TransferError: String, Error { case invalid, duplicate, unavailable, expired, wrongDevice, wrongInvitation, alreadyImported }

@available(iOS 17, macOS 14, *)
enum Transfer {
  enum Purpose: String { case deposit, recovery }
  static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256

  // Canonical encodings keep the displayed fingerprint identical on both devices.
  static func packet(_ type: String, _ data: Data) -> String {
    "cake-guardian.1." + type + "." + data.base64EncodedString()
  }
  static func parse(_ text: String, _ type: String) throws -> Data {
    let prefix = "cake-guardian.1." + type + "."
    guard text.utf8.count <= 2200, text.hasPrefix(prefix),
      let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
      packet(type, data) == text
    else { throw TransferError.invalid }
    return data
  }
  static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  static func request(_ publicKey: P256.KeyAgreement.PublicKey, _ purpose: Purpose) -> String {
    packet(purpose.rawValue, publicKey.x963Representation)
  }
  static func newOffer(now: Date = Date()) -> String {
    let day = UInt32(now.timeIntervalSince1970 / 86400).bigEndian
    return packet(
      "offer",
      withUnsafeBytes(of: day) { Data($0) }
        + SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
  }
  static func validateOffer(_ offer: String, now: Date = Date()) throws {
    let bytes = try parse(offer, "offer")
    guard bytes.count == 36 else { throw TransferError.invalid }
    let issued = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    let age = Int(now.timeIntervalSince1970 / 86400) - Int(issued)
    guard age >= 0 else { throw TransferError.invalid }
    guard age < 30 else { throw TransferError.expired }
  }
  static func response(to offer: String, key: P256.KeyAgreement.PublicKey) throws -> String {
    let nonce = try parse(offer, "offer")
    guard nonce.count == 36 else { throw TransferError.invalid }
    return packet("custody-key", nonce + key.x963Representation)
  }
  static func readResponse(_ text: String) throws -> (
    offer: String, key: P256.KeyAgreement.PublicKey
  ) {
    let bytes = try parse(text, "custody-key")
    guard bytes.count == 101 else { throw TransferError.invalid }
    let key = try P256.KeyAgreement.PublicKey(x963Representation: Data(bytes.suffix(65)))
    return (packet("offer", Data(bytes.prefix(36))), key)
  }
  static func recipient(_ request: String, purpose: Purpose) throws -> P256.KeyAgreement.PublicKey {
    if purpose == .deposit && request.hasPrefix("cake-guardian.1.custody-key.") {
      return try readResponse(request).key
    }
    return try P256.KeyAgreement.PublicKey(x963Representation: parse(request, purpose.rawValue))
  }
  static func seal(_ payload: Data, to request: String, purpose: Purpose) throws -> String {
    let key = try recipient(request, purpose: purpose)
    var sender = try HPKE.Sender(recipientKey: key, ciphersuite: suite, info: Data(request.utf8))
    let cipher = try sender.seal(payload)
    let recipientID = Data(SHA256.hash(data: Data(request.utf8)))
    return packet(purpose.rawValue + "-reply", recipientID + sender.encapsulatedKey + cipher)
  }
  static func open<Key: HPKEDiffieHellmanPrivateKey>(
    _ reply: String, key: Key,
    purpose: Purpose, requestText: String? = nil
  ) throws -> Data where Key.PublicKey == P256.KeyAgreement.PublicKey {
    let data = try parse(reply, purpose.rawValue + "-reply")
    guard data.count > 113 else { throw TransferError.invalid }
    let context = requestText ?? request(key.publicKey, purpose)
    guard
      try recipient(context, purpose: purpose).x963Representation
        == key.publicKey.x963Representation
    else { throw TransferError.invalid }
    let info = Data(context.utf8)
    guard Data(data.prefix(32)) == Data(SHA256.hash(data: info)) else {
      throw TransferError.invalid
    }
    var recipient = try HPKE.Recipient(
      privateKey: key, ciphersuite: suite,
      info: info, encapsulatedKey: Data(data.dropFirst(32).prefix(65)))
    return try recipient.open(Data(data.dropFirst(97)))
  }

  static func validateRecovery(_ share: Data, alongside existing: [String: Any]?) throws {
    _ = try setID(share)
    guard let existing else { return }
    guard let label = existing["label"] as? String,
      let indexes = existing["indexes"] as? [Int], indexes.count <= 255,
      existing["threshold"] as? Int == Int(share[2]),
      existing["total"] as? Int == Int(share[3]),
      !indexes.contains(Int(share[1])),
      try Self.label(of: share) == Data(label.utf8)
    else { throw TransferError.invalid }
  }

  /// The label of a share whose layout and checksum are right. Mirrors both formats of the
  /// threshold_recovery SDK. Format 2 has a backup ID of 16 bytes before the length of the
  /// label, 97 bytes of points instead of 32 and a checksum that also covers that length.
  /// Only Cake reconstructs or derives wallet keys.
  private static func label(of share: Data) throws -> Data {
    let bytes = [UInt8](share)
    guard (70...1245).contains(bytes.count), (1...2).contains(bytes[0]),
      bytes[1] > 0, bytes[1] <= bytes[3], bytes[2] >= 3, bytes[2] <= bytes[3]
    else { throw TransferError.invalid }
    let (start, points) = bytes[0] == 1 ? (6, 32) : (22, 97)
    let end = start + Int(bytes[start - 2]) * 256 + Int(bytes[start - 1])
    guard bytes.count == end + points + 32 else { throw TransferError.invalid }
    let header = bytes[0] == 1 ? 4 : start
    guard
      Data(SHA256.hash(data: Data(bytes[..<header] + bytes[start..<(end + points)])))
        == Data(bytes.suffix(32))
    else { throw TransferError.invalid }
    return Data(bytes[start..<end])
  }

  static func setID(_ share: Data) throws -> String {
    guard let fields = try JSONSerialization.jsonObject(with: label(of: share)) as? [Any],
      fields.count == 5, let id = fields[2] as? String,
      id.utf8.count == 32, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { throw TransferError.invalid }
    guard let height = fields[3] as? NSNumber, CFGetTypeID(height) != CFBooleanGetTypeID(),
      (0...Double(UInt32.max)).contains(height.doubleValue),
      height.doubleValue.rounded() == height.doubleValue,
      let version = fields[0] as? String, let kind = fields[1] as? String,
      let identity = fields[4] as? String
    else { throw TransferError.invalid }
    if version == "cake-ios-1" && kind == "monero" {
      guard identity.utf8.count == 95 else { throw TransferError.invalid }
    } else {
      let supported =
        (version == "cake-ios-3" && kind == "monero")
        || (version == "cake-ios-2" && ["zcash-16", "zcash-32"].contains(kind))
      guard supported, identity.utf8.count == 64,
        identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
      else { throw TransferError.invalid }
    }
    return id
  }
}
