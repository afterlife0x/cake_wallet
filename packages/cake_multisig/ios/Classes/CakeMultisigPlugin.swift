import CryptoKit
import Flutter
import LocalAuthentication
import Security
import UIKit
import UniformTypeIdentifiers

/// Keeps the multisig wrapping key: 32 random bytes that encrypt the device
/// keys, group keys and wallet state at rest (rust/src/storage.rs).
///
/// The key is wrapped with a Secure Enclave key that can only be used while
/// the device is unlocked and never leaves this device, the accessibility
/// Cake Wallet gives its own wallet secrets in the keychain. Turning the
/// device passcode off does not delete it. Opening it shows no prompt of its
/// own: like the rest of the host app's wallets, the multisig groups sit
/// behind the app's own lock (Cake Wallet's PIN), and the app authenticates
/// the user before a payment is signed. It has its own tag, apart from the
/// Guardians archive key in Cake Wallet's AppDelegate.
///
/// Earlier versions used other Secure Enclave keys, which are moved to the
/// current one the first time they are opened; the wrapping key itself, and
/// so every stored record, stays the same:
///
/// - v1 needed Face ID, Touch ID or the passcode for every use
///   (`.userPresence`): opened once more with that prompt.
/// - v2 only existed while a passcode was set
///   (`kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`): iOS deleted it, and
///   every record it protected, when the user turned the passcode off.
///   Opened without a prompt.
///
/// The unwrapped key goes straight to Rust through
/// `cake_multisig_deposit_wrapping_key`, which copies it and overwrites this
/// side's buffer. Dart only receives a single-use token for
/// `WrappingKeyHandle.claim`, never the key.
public class CakeMultisigPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "cake_multisig/keystore", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(CakeMultisigPlugin(), channel: channel)
    let files = FlutterMethodChannel(
      name: "cake_multisig/files", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(MultisigFiles.shared, channel: files)
  }

  private let queue = DispatchQueue(label: "cake_multisig.keystore")

  /// Wrapped with a key that needs the owner for every use: only
  /// proof-of-concept builds made it, and `migrate` moves it. No released
  /// build ever did, so the migrations can go before a release.
  private static let presenceTag = Data("com.cakewallet.multisig.wrapping.v1".utf8)
  private static let presenceVersion: UInt8 = 1
  /// Wrapped with a key that only existed while a passcode was set.
  private static let passcodeTag = Data("com.cakewallet.multisig.wrapping.v2".utf8)
  private static let passcodeVersion: UInt8 = 2
  /// Wrapped with a key usable while the device is unlocked (current).
  private static let keyTag = Data("com.cakewallet.multisig.wrapping.v3".utf8)
  private static let blobVersion: UInt8 = 3
  private static let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "available":
      result(Self.secureEnclaveAvailable)
    case "exists":
      result(FileManager.default.fileExists(atPath: Self.blobURL.path))
    case "create":
      queue.async {
        let outcome = Self.create()
        DispatchQueue.main.async { result(outcome) }
      }
    case "unlock":
      guard let reason = call.arguments as? String, !reason.isEmpty else {
        return result(Self.error("argument", "A reason for the prompt is required."))
      }
      queue.async {
        let blob: Data
        switch Self.readBlob() {
        case .blob(let data):
          blob = data
        case .refused(let failure):
          return DispatchQueue.main.async { result(failure) }
        }
        if blob.first == Self.blobVersion {
          let outcome = Self.unwrapAndDeposit(blob.dropFirst(), tag: Self.keyTag, context: nil)
          return DispatchQueue.main.async { result(outcome) }
        }
        if blob.first == Self.passcodeVersion {
          // No prompt: it moves to the current key at once.
          let outcome = Self.migrate(blob.dropFirst(), from: Self.passcodeTag, context: nil)
          return DispatchQueue.main.async { result(outcome) }
        }
        // The oldest key: one last prompt, then it moves to the current key.
        DispatchQueue.main.async {
          Self.authenticate(reason: reason) { context, failure in
            guard let context = context else { return result(failure) }
            self.queue.async {
              let outcome = Self.migrate(blob.dropFirst(), from: Self.presenceTag, context: context)
              context.invalidate()
              DispatchQueue.main.async { result(outcome) }
            }
          }
        }
      }
    case "wipe":
      queue.async {
        // A key deposited for Dart but never claimed must not survive.
        cake_multisig_purge_wrapping_key()
        let gone = [Self.keyTag, Self.passcodeTag, Self.presenceTag]
          .map { SecItemDelete(Self.keyQuery($0) as CFDictionary) }
          .allSatisfy { $0 == errSecSuccess || $0 == errSecItemNotFound }
        let removed: Bool
        do {
          try FileManager.default.removeItem(at: Self.blobURL)
          removed = true
        } catch CocoaError.fileNoSuchFile {
          removed = true
        } catch {
          removed = false
        }
        DispatchQueue.main.async {
          if gone && removed {
            result(nil)
          } else {
            result(Self.error("storage", "The wrapping key could not be deleted."))
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Key creation and use

  /// Creates the wrapping key, stores it wrapped and deposits it in Rust.
  /// Refuses to replace an existing key: it may protect stored records.
  private static func create() -> Any {
    guard secureEnclaveAvailable else {
      return error("unavailable", "This device has no Secure Enclave.")
    }
    if FileManager.default.fileExists(atPath: blobURL.path) {
      return error("exists", "A wrapping key already exists on this device.")
    }
    var key = Data(count: 32)
    defer { wipe(&key) }
    let status = key.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
    guard status == errSecSuccess else { return error("storage", "No randomness.") }
    if let failure = store(key) { return failure }
    return deposit(&key)
  }

  /// Wraps `key` with the current Secure Enclave key (created if missing)
  /// and saves it. Nil on success.
  private static func store(_ key: Data) -> FlutterError? {
    guard let enclaveKey = enclaveKey(createIfMissing: true),
          let publicKey = SecKeyCopyPublicKey(enclaveKey),
          SecKeyIsAlgorithmSupported(publicKey, .encrypt, algorithm),
          let wrapped = SecKeyCreateEncryptedData(publicKey, algorithm, key as CFData, nil) as Data? else {
      return error("storage", "The key could not be wrapped.")
    }
    var blob = Data([blobVersion])
    blob.append(wrapped)
    do {
      try write(blob)
    } catch {
      return Self.error("storage", "The wrapped key could not be saved.")
    }
    return nil
  }

  /// Opens a key wrapped with an earlier Secure Enclave key, wraps it with
  /// the current key and deletes the old one. If moving it fails, the key is
  /// still handed over and the old wrapping stays: the next unlock retries.
  private static func migrate(_ wrapped: Data, from tag: Data, context: LAContext?) -> Any {
    switch unwrap(wrapped, tag: tag, context: context) {
    case .failure(let failure):
      return failure
    case .success(var key):
      defer { wipe(&key) }
      if store(key) == nil {
        _ = SecItemDelete(keyQuery(tag) as CFDictionary)
      }
      return deposit(&key)
    }
  }

  /// The wrapped key. Only a file that does not exist is "missing": with
  /// complete file protection the file cannot be read while the device is
  /// locked, and that must not look like a lost key.
  private enum BlobRead {
    case blob(Data)
    case refused(FlutterError)
  }

  private static func readBlob() -> BlobRead {
    let blob: Data
    do {
      blob = try Data(contentsOf: blobURL)
    } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
      return .refused(Self.error("missing", "No wrapping key on this device."))
    } catch {
      return .refused(Self.error("locked", "The wrapping key cannot be read now; unlock the device and try again."))
    }
    guard [blobVersion, passcodeVersion, presenceVersion].contains(blob.first) else {
      return .refused(Self.error("storage", "The wrapping key file has an unknown format."))
    }
    return .blob(blob)
  }

  private static func unwrapAndDeposit(_ wrapped: Data, tag: Data, context: LAContext?) -> Any {
    switch unwrap(wrapped, tag: tag, context: context) {
    case .failure(let failure):
      return failure
    case .success(var key):
      defer { wipe(&key) }
      return deposit(&key)
    }
  }

  private enum Unwrapped {
    case success(Data)
    case failure(FlutterError)
  }

  private static func unwrap(_ wrapped: Data, tag: Data, context: LAContext?) -> Unwrapped {
    func error(_ code: String, _ message: String) -> Unwrapped { .failure(Self.error(code, message)) }
    let enclaveKey: SecKey
    switch lookUpEnclaveKey(tag: tag, context: context) {
    case .found(let key):
      enclaveKey = key
    case .notFound:
      // The v2 key only existed while a passcode was set.
      return tag == passcodeTag
        ? error("missing", "The device passcode was turned off, which destroyed the multisig key on this device.")
        : error("missing", "The Secure Enclave key is gone.")
    case .unavailable(let status):
      return status == errSecInteractionNotAllowed
        ? error("locked", "The Secure Enclave key cannot be used now; unlock the device and try again.")
        : error("storage", "The Secure Enclave key could not be read (\(status)).")
    }
    guard SecKeyIsAlgorithmSupported(enclaveKey, .decrypt, algorithm) else {
      return error("storage", "The Secure Enclave key does not support this algorithm.")
    }
    var failure: Unmanaged<CFError>?
    guard let key = SecKeyCreateDecryptedData(enclaveKey, algorithm, wrapped as CFData, &failure) as Data? else {
      let reason = failure?.takeRetainedValue()
      if let reason = reason, CFErrorGetDomain(reason) as String == NSOSStatusErrorDomain,
         [errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed].contains(OSStatus(CFErrorGetCode(reason))) {
        return error("authentication", "The device owner was not authenticated.")
      }
      return error("storage", "The key could not be unwrapped.")
    }
    guard key.count == 32 else {
      var bad = key
      wipe(&bad)
      return error("storage", "The unwrapped key has the wrong size.")
    }
    return .success(key)
  }

  /// Hands the key to Rust, which overwrites `key`, and returns the token.
  private static func deposit(_ key: inout Data) -> Any {
    let token = key.withUnsafeMutableBytes { bytes -> Int64 in
      cake_multisig_deposit_wrapping_key(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
    }
    return token > 0 ? NSNumber(value: token) : error("storage", "The key could not be handed over.")
  }

  private static func wipe(_ data: inout Data) {
    let count = data.count
    data.withUnsafeMutableBytes { bytes in
      if let base = bytes.baseAddress { memset_s(base, count, 0, count) }
    }
  }

  // MARK: - Secure Enclave

  // The simulator has no Secure Enclave and no passcode. In simulator builds
  // only, a software key in the simulator's own keychain stands in for the
  // Secure Enclave key and the owner prompt is skipped, so the multisig
  // screens can be tried on a Mac. Device builds do not contain this: the
  // condition is decided when compiling, not at run time.
  #if targetEnvironment(simulator)
  private static let simulator = true
  #else
  private static let simulator = false
  #endif

  private static var secureEnclaveAvailable: Bool { simulator || SecureEnclave.isAvailable }

  private static func keyQuery(_ tag: Data) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
      kSecAttrApplicationTag as String: tag,
    ]
    if !simulator { query[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave }
    return query
  }

  private enum EnclaveLookup {
    case found(SecKey)
    case notFound
    /// Any other keychain status, such as errSecInteractionNotAllowed while
    /// the device is locked. The key may well still exist.
    case unavailable(OSStatus)
  }

  private static func lookUpEnclaveKey(tag: Data, context: LAContext? = nil) -> EnclaveLookup {
    var query = keyQuery(tag)
    query[kSecReturnRef as String] = true
    if let context = context { query[kSecUseAuthenticationContext as String] = context }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let item = item, CFGetTypeID(item) == SecKeyGetTypeID() {
      return .found(item as! SecKey)
    }
    return status == errSecItemNotFound || status == errSecSuccess ? .notFound : .unavailable(status)
  }

  /// The current key: usable while the device is unlocked, no prompt, kept
  /// whether or not a passcode is set (Secure Enclave keys do not need one).
  private static func enclaveKey(createIfMissing: Bool) -> SecKey? {
    let status: OSStatus
    switch lookUpEnclaveKey(tag: keyTag) {
    case .found(let key):
      return key
    case .notFound:
      status = errSecItemNotFound
    case .unavailable(let other):
      status = other
    }
    guard status == errSecItemNotFound, createIfMissing,
          let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, simulator ? [] : [.privateKeyUsage], nil)
    else { return nil }
    var attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: keyTag,
        kSecAttrAccessControl as String: access,
      ],
    ]
    if !simulator { attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave }
    return SecKeyCreateRandomKey(attributes as CFDictionary, nil)
  }

  // MARK: - Authentication

  /// The prompt for an old key, once; the context is invalidated right after
  /// use. Main thread only.
  private static func authenticate(reason: String, _ completion: @escaping (LAContext?, FlutterError?) -> Void) {
    if simulator { return completion(LAContext(), nil) }
    whenActive {
      let context = LAContext()
      context.localizedReason = reason
      context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, failure in
        DispatchQueue.main.async {
          if success { return completion(context, nil) }
          context.invalidate()
          let code = (failure as? LAError)?.code
          if code == .userCancel || code == .appCancel || code == .systemCancel || code == .userFallback {
            completion(nil, error("cancelled", "Authentication was cancelled."))
          } else if code == .passcodeNotSet {
            // The v1 key only existed while a passcode was set: iOS deleted
            // it when the passcode was turned off, and every record it sealed
            // is lost with it. Say so plainly rather than "unavailable".
            completion(nil, error("missing",
              "The device passcode was turned off, which destroyed the multisig key on this device."))
          } else {
            completion(nil, error("authentication", "The device owner was not authenticated."))
          }
        }
      }
    }
  }

  /// iOS refuses an authentication started while the app is inactive, for
  /// example right after another Face ID sheet closes.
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

  // MARK: - File

  private static var directory: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("cake_multisig", isDirectory: true)
  }

  private static var blobURL: URL { directory.appendingPathComponent("wrapping_key") }

  /// Atomic write, complete file protection, no iCloud or iTunes backup:
  /// a restored backup could not open it anyway, since the Secure Enclave key
  /// never leaves this device.
  private static func write(_ blob: Data) throws {
    var directory = self.directory
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.protectionKey: FileProtectionType.complete])
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    // `create` checked that no key exists, on this serial queue; a migration
    // replaces the old wrapping of the same key on purpose.
    // (`.withoutOverwriting` cannot be combined with `.atomic`.)
    var file = blobURL
    try blob.write(to: file, options: [.atomic, .completeFileProtection])
    try file.setResourceValues(values)
  }

  private static func error(_ code: String, _ message: String) -> FlutterError {
    FlutterError(code: code, message: message, details: nil)
  }
}

/// Backup files in and out, with the system's own sheets: the share sheet
/// (Save to Files, AirDrop...) for a file made here, and the document picker
/// for one to restore. Both apps get the same behavior without a file
/// package of their own.
final class MultisigFiles: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
  static let shared = MultisigFiles()

  /// The largest file read: the core refuses larger backup files anyway.
  private static let maxBytes = 1 << 20

  private var picking: FlutterResult?

  static func register(with registrar: FlutterPluginRegistrar) {}

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "share":
      guard let arguments = call.arguments as? [String: Any],
            let name = arguments["name"] as? String,
            let bytes = arguments["bytes"] as? FlutterStandardTypedData else {
        return result(FlutterError(code: "argument", message: "A name and bytes are required.", details: nil))
      }
      share(name: name, data: bytes.data, result: result)
    case "pick":
      pick(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// True once the user saved or sent the file; false if they closed the
  /// sheet. The temporary copy is deleted either way.
  private func share(name: String, data: Data, result: @escaping FlutterResult) {
    guard let presenter = Self.topController() else {
      return result(FlutterError(code: "unavailable", message: "Nothing to present from.", details: nil))
    }
    let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: " ")
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    let file = folder.appendingPathComponent(safe.isEmpty ? "multisig-backup" : safe)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try data.write(to: file, options: [.atomic, .completeFileProtection])
    } catch {
      return result(FlutterError(code: "storage", message: "The file could not be prepared.", details: nil))
    }
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    sheet.completionWithItemsHandler = { _, completed, _, _ in
      try? FileManager.default.removeItem(at: folder)
      result(completed)
    }
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY, width: 0, height: 0)
    }
    presenter.present(sheet, animated: true)
  }

  /// The chosen file's bytes, or nil if the user cancelled.
  private func pick(result: @escaping FlutterResult) {
    guard picking == nil else {
      return result(FlutterError(code: "busy", message: "A file is already being chosen.", details: nil))
    }
    guard let presenter = Self.topController() else {
      return result(FlutterError(code: "unavailable", message: "Nothing to present from.", details: nil))
    }
    picking = result
    let picker: UIDocumentPickerViewController
    if #available(iOS 14.0, *) {
      picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
    } else {
      picker = UIDocumentPickerViewController(documentTypes: ["public.data"], in: .import)
    }
    picker.allowsMultipleSelection = false
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = picking else { return }
    picking = nil
    guard let url = urls.first else { return result(nil) }
    defer { try? FileManager.default.removeItem(at: url) }
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size <= Self.maxBytes, let data = try? Data(contentsOf: url), data.count <= Self.maxBytes else {
      return result(FlutterError(code: "tooLarge", message: "That file is not a multisig backup.", details: nil))
    }
    result(FlutterStandardTypedData(bytes: data))
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    picking?(nil)
    picking = nil
  }

  private static func topController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
