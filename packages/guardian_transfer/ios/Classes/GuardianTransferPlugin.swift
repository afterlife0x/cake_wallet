import CoreImage
import CryptoKit
import Flutter
import ImageIO
import LocalAuthentication
import PhotosUI
import Security
import UIKit

private struct ExistingGuardian: Error { let id: String }

extension Vault {
  fileprivate static func file() throws -> URL {
    let fm = FileManager.default
    var dir = try fm.url(
      for: .libraryDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true
    ).appendingPathComponent("GuardianTransfers")
    try fm.createDirectory(
      at: dir, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try dir.setResourceValues(flags)
    return dir.appendingPathComponent("vault")
  }
  fileprivate static func load() throws -> Vault {
    do { return try JSONDecoder().decode(Vault.self, from: Data(contentsOf: file())) } catch let e
      as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileReadNoSuchFileError
    {
      return Vault()
    }
  }
  fileprivate func save() throws {
    try JSONEncoder().encode(self).write(
      to: Self.file(), options: [.atomic, .completeFileProtection])
  }
}

public class GuardianTransferPlugin: NSObject, FlutterPlugin, PHPickerViewControllerDelegate {
  private let queue = DispatchQueue(label: "guardian.transfer.v1")

  // The device owner authentication of the current vault session (see
  // GuardianTransfer.authorize in Dart). Saving, returning or showing a held
  // Guardian passes it to the Secure Enclave key, which accepts the evaluated
  // context, so the user is not asked again for each step. It ends with the
  // Dart session ("endSession") and after ten minutes at most.
  private static let sessionLock = NSLock()
  private static var session: (context: LAContext, since: Date)?
  private static let sessionLifetime: TimeInterval = 600

  private static func sessionContext() -> LAContext? {
    sessionLock.lock()
    defer { sessionLock.unlock() }
    guard let current = session else { return nil }
    if Date().timeIntervalSince(current.since) < sessionLifetime { return current.context }
    current.context.invalidate()
    session = nil
    return nil
  }

  private static func setSession(_ context: LAContext?) {
    sessionLock.lock()
    defer { sessionLock.unlock() }
    if let previous = session?.context, previous !== context { previous.invalidate() }
    session = context.map { ($0, Date()) }
  }

  /// Runs [action] once the app is active: iOS refuses an authentication
  /// started while the app is still inactive and reports it as a failure.
  private static func whenActive(_ action: @escaping () -> Void) {
    if UIApplication.shared.applicationState == .active { return action() }
    var observer: NSObjectProtocol?
    observer = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { _ in
      if let observer = observer { NotificationCenter.default.removeObserver(observer) }
      action()
    }
  }

  private static func isAuthenticationError(_ error: Error) -> Bool {
    let ns = error as NSError
    return ns.domain == LAError.errorDomain
      || (ns.domain == NSOSStatusErrorDomain
        && [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed].contains(OSStatus(ns.code)))
  }

  /// Runs [operation] with the session's authentication; if the system no
  /// longer accepts it, the session ends and the operation runs once more
  /// with a fresh context, which asks the user.
  private static func authenticated<T>(_ reason: String, _ operation: (LAContext) throws -> T) throws -> T {
    if let context = sessionContext() {
      do { return try operation(context) } catch where isAuthenticationError(error) { setSession(nil) }
    }
    let context = LAContext()
    context.localizedReason = reason
    return try operation(context)
  }
  private var pickerResult: FlutterResult?
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "cake.guardian.transfer", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(GuardianTransferPlugin(), channel: channel)
  }
  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(iOS 17, *) else {
      result(
        call.method == "available"
          ? false : FlutterError(code: "unsupported", message: nil, details: nil))
      return
    }
    if call.method == "available" {
      result(SecureEnclave.isAvailable)
      return
    }
    if call.method == "authorize" {
      let requested = (call.arguments as? [String: Any])?["reason"] as? String
      let reason = requested.flatMap { $0.isEmpty || $0.count > 120 ? nil : $0 }
        ?? "Access Offline Guardians"
      Self.whenActive {
        let context = LAContext()
        // Without a passcode the system cannot ask at all: say so, so that
        // the app can tell the user what to change.
        var unavailable: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &unavailable) else {
          if unavailable?.code == LAError.Code.passcodeNotSet.rawValue {
            result(FlutterError(code: "passcodeNotSet", message: nil, details: nil))
          } else {
            result(false)
          }
          return
        }
        context.localizedReason = reason
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
          success, _ in
          DispatchQueue.main.async {
            if success { Self.setSession(context) } else { context.invalidate() }
            result(success)
          }
        }
      }
      return
    }
    if call.method == "endSession" {
      Self.setSession(nil)
      result(nil)
      return
    }
    if call.method == "copy" || call.method == "openLink" {
      guard let args = call.arguments as? [String: Any], let text = args["text"] as? String,
        text.utf8.count <= 2200 else {
        result(FlutterError(code: "invalid", message: nil, details: nil))
        return
      }
      if call.method == "copy" {
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [
          .localOnly: true, .expirationDate: Date().addingTimeInterval(300),
        ])
        result(nil)
      } else if text.hasPrefix("cupcake-guardian://import/"), let url = URL(string: text) {
        UIApplication.shared.open(url, options: [:]) { result($0) }
      } else { result(false) }
      return
    }
    if call.method == "photo" {
      guard pickerResult == nil,
        var root = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene }).filter({ $0.activationState == .foregroundActive })
          .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController
      else {
        result(nil)
        return
      }
      while let child = root.presentedViewController { root = child }
      var config = PHPickerConfiguration()
      config.filter = .images
      let picker = PHPickerViewController(configuration: config)
      picker.delegate = self
      pickerResult = result
      root.present(picker, animated: true)
      return
    }
    let args = call.arguments as? [String: Any] ?? [:]
    queue.async {
      do {
        let value = try self.run(call.method, args)
        DispatchQueue.main.async { result(value) }
      } catch {
        let ns = error as NSError
        let code: String
        let existing = error as? ExistingGuardian
        if existing != nil { code = "sameBackup" }
        else if let transfer = error as? TransferError { code = transfer.rawValue }
        else if ns.domain == LAError.errorDomain ||
          (ns.domain == NSOSStatusErrorDomain && [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed].contains(OSStatus(ns.code))) {
          code = "authentication"
        } else if ns.domain == NSCocoaErrorDomain { code = "storage" }
        else { code = "deviceOperation" }
        DispatchQueue.main.async { result(FlutterError(code: code, message: nil, details: existing?.id)) }
      }
    }
  }

  @available(iOS 14, *)
  public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    let callback = pickerResult
    pickerResult = nil
    guard let item = results.first else {
      callback?(nil)
      return
    }
    item.itemProvider.loadFileRepresentation(forTypeIdentifier: "public.image") { url, _ in
      var text: String?
      if let url = url, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
        let thumb = CGImageSourceCreateThumbnailAtIndex(
          src, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
          ] as CFDictionary),
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
      {
        let features = detector.features(in: CIImage(cgImage: thumb))
        if features.count == 1 { text = (features[0] as? CIQRCodeFeature)?.messageString }
      }
      DispatchQueue.main.async { callback?(text ?? "") }
    }
  }

  @available(iOS 17, *)
  private func run(_ method: String, _ args: [String: Any]) throws -> Any? {
    func string(_ key: String) throws -> String {
      guard let value = args[key] as? String, value.utf8.count <= 2200 else {
        throw TransferError.invalid
      }
      return value
    }
    typealias Key = SecureEnclave.P256.KeyAgreement.PrivateKey
    let text = args["text"] as? String ?? ""
    guard text.utf8.count <= 2200 else { throw TransferError.invalid }
    if method == "fingerprint" { return Transfer.digest(Data(text.utf8)) }
    if method == "qr" {
      let filter = CIFilter(name: "CIQRCodeGenerator")
      filter?.setValue(Data(text.utf8), forKey: "inputMessage")
      filter?.setValue("M", forKey: "inputCorrectionLevel")
      guard let qr = filter?.outputImage else { throw TransferError.invalid }
      let padded = qr.composited(over: CIImage(color: .white)).cropped(
        to: qr.extent.insetBy(dx: -4, dy: -4))
      let scaled = padded.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
      guard let image = CIContext().createCGImage(scaled, from: scaled.extent),
        let png = UIImage(cgImage: image).pngData()
      else { throw TransferError.invalid }
      return FlutterStandardTypedData(bytes: png)
    }
    if method == "wipe" {
      // CryptoKit Secure Enclave keys are not Keychain items. Their only copy
      // is the encrypted dataRepresentation stored in the vault, so deleting
      // the vault file destroys every pending and held key.
      let file = try Vault.file()
      if FileManager.default.fileExists(atPath: file.path) {
        try FileManager.default.removeItem(at: file)
      }
      return nil
    }
    var vault = try Vault.load()
    let purpose: Transfer.Purpose = try {
      guard let raw = args["purpose"] as? String else { return .deposit }
      guard let p = Transfer.Purpose(rawValue: raw) else { throw TransferError.invalid }
      return p
    }()
    switch method {
    case "inspectImport":
      if text.hasPrefix("cake-guardian.1.offer.") {
        if let item = vault.held.first(where: { _, held in
          guard let request = held.request else { return false }
          return (try? Transfer.readResponse(request).offer) == text
        }) { return ["kind": "used", "id": item.key] }
        try Transfer.validateOffer(text)
        return ["kind": "offer"]
      }
      let envelope = try Transfer.parse(text, "deposit-reply")
      guard (215...1390).contains(envelope.count) else { throw TransferError.invalid }
      let recipientID = envelope.prefix(32).map { String(format: "%02x", $0) }.joined()
      if let expected = args["expectedReply"] as? String,
        Transfer.digest(Data(expected.utf8)) != recipientID { throw TransferError.wrongInvitation }
      if let item = vault.held.first(where: { $0.value.envelope == text }) { return ["kind": "used", "id": item.key] }
      guard let entry = vault.pending[recipientID] else { throw TransferError.wrongDevice }
      guard Date().timeIntervalSince(entry.created) <= Vault.lifetime else { throw TransferError.expired }
      return ["kind": "deposit", "expires": Int64(entry.created.addingTimeInterval(Vault.lifetime).timeIntervalSince1970 * 1000)]
    case "activeSetup": return vault.activeSetup()
    case "setupProgress":
      let id = Transfer.digest(Data(text.utf8))
      guard let entry = vault.pending[id], entry.request == text else { return nil }
      if args["pause"] as? Bool == true {
        guard vault.activeReplyID == id || vault.activeReplyID == nil else { return nil }
        vault.activeReplyID = ""
      } else {
        vault.activeReplyID = id
        vault.waitingForDelivery = args["waiting"] as? Bool ?? true
      }
      try vault.save()
      return nil
    case "importDates": return vault.held.compactMapValues { $0.importedAt.map { Int64($0.timeIntervalSince1970 * 1000) } }
    case "pending":
      let cutoff = Date().addingTimeInterval(-Vault.lifetime)
      return vault.pending.filter { purpose == .deposit || $0.value.created >= cutoff }
        .sorted { $0.value.created > $1.value.created }.compactMap { entry -> [String: Any]? in
          guard let request = entry.value.request else { return nil }
          if purpose == .deposit {
            guard (try? Transfer.readResponse(request)) != nil else { return nil }
          } else if (try? Transfer.parse(request, purpose.rawValue)) == nil { return nil }
          return ["id": entry.key, "text": request, "expired": entry.value.created < cutoff, "created": Int64(entry.value.created.timeIntervalSince1970 * 1000), "expires": Int64(entry.value.created.addingTimeInterval(Vault.lifetime).timeIntervalSince1970 * 1000)]
        }
    case "offer":
      if !text.isEmpty, (try? Transfer.validateOffer(text)) != nil { return text }
      return Transfer.newOffer()
    case "answerOffer", "request":
      // Dropping an expired record discards its wrapped key for good.
      let cutoff = Date().addingTimeInterval(-Vault.lifetime)
      vault.pending = vault.pending.filter { $0.value.created >= cutoff }
      if method == "answerOffer" {
        try Transfer.validateOffer(text)
        let recorded =
          vault.pending.values.compactMap(\.request) + vault.held.values.compactMap(\.request)
        if let existing = recorded.first(where: { (try? Transfer.readResponse($0).offer) == text })
        {
          let id = Transfer.digest(Data(existing.utf8))
          if vault.pending[id] != nil {
            vault.activeReplyID = id; vault.waitingForDelivery = false
            try vault.save()
          }
          return existing
        }
      } else if purpose != .recovery {
        throw TransferError.invalid
      }
      guard vault.pending.count < 512,
        let acl = SecAccessControlCreateWithFlags(
          nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
          [.privateKeyUsage, .userPresence], nil)
      else { throw TransferError.unavailable }
      let key = try Key(accessControl: acl)
      let request =
        method == "answerOffer"
        ? try Transfer.response(to: text, key: key.publicKey)
        : Transfer.request(key.publicKey, purpose)
      let id = Transfer.digest(Data(request.utf8))
      if method == "answerOffer" { vault.activeReplyID = id; vault.waitingForDelivery = false }
      vault.pending[id] = Pending(
        wrappedKey: key.dataRepresentation, created: Date(), request: request)
      try vault.save()
      return request
    case "outgoing":
      return vault.envelope(for: text, proof: try string("proof"))
    case "send":
      guard let share = (args["share"] as? FlutterStandardTypedData)?.data else {
        throw TransferError.invalid
      }
      let sent = try vault.send(share, to: text, expectedOffer: string("offer"))
      try vault.save()
      return ["text": sent.envelope, "proof": sent.proof]
    case "accept":
      let data = try Transfer.parse(text, purpose.rawValue + "-reply")
      let recipientID = data.prefix(32).map { String(format: "%02x", $0) }.joined()
      if purpose == .deposit, vault.held.values.contains(where: { $0.envelope == text }) {
        throw TransferError.alreadyImported
      }
      guard let entry = vault.pending[recipientID] else { throw TransferError.wrongDevice }
      guard Date().timeIntervalSince(entry.created) <= Vault.lifetime else { throw TransferError.expired }
      let payload = try Self.authenticated(
        purpose == .deposit ? "Save the Guardian in Cupcake" : "Receive your Guardian"
      ) { auth in
        let key = try Key(dataRepresentation: entry.wrappedKey, authenticationContext: auth)
        return try Transfer.open(text, key: key, purpose: purpose, requestText: entry.request)
      }
      if purpose == .recovery {
        try Transfer.validateRecovery(payload, alongside: args["existing"] as? [String: Any])
        // Removing the record discards the one-time recovery key.
        vault.pending.removeValue(forKey: recipientID)
        try vault.save()
        return FlutterStandardTypedData(bytes: payload)
      }
      guard payload.count >= 102 else { throw TransferError.invalid }
      let id = try Transfer.setID(Data(payload.dropFirst(32)))
      guard vault.held[id] == nil else { throw ExistingGuardian(id: id) }
      let name = try string("name").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty, name.count <= 64 else { throw TransferError.invalid }
      try vault.accept(id: id, requestID: recipientID, name: name, envelope: text)
      try vault.save()
      return Transfer.packet("receipt", Data(payload.prefix(32)))
    case "list": return vault.held.mapValues { $0.name }
    case "return", "receipt", "forget":
      guard let held = try vault.held[string("id")] else { throw TransferError.invalid }
      let payload = try Self.authenticated("Access Offline Guardians") { auth in
        let key = try Key(dataRepresentation: held.wrappedKey, authenticationContext: auth)
        return try Transfer.open(
          held.envelope, key: key, purpose: .deposit, requestText: held.request)
      }
      if method == "forget" {
        // Removing the record discards its wrapped Secure Enclave key.
        vault.held.removeValue(forKey: try string("id"))
        try vault.save()
        return nil
      }
      if method == "receipt" { return Transfer.packet("receipt", Data(payload.prefix(32))) }
      return try Transfer.seal(Data(payload.dropFirst(32)), to: text, purpose: .recovery)
    default: throw TransferError.invalid
    }
  }
}
