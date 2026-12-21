import UIKit
import WidgetKit
import Flutter
import CallKit
import Security
import UniformTypeIdentifiers
import LocalAuthentication

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private static let marketWriter = DispatchQueue(label: "com.cakewallet.market-writer", qos: .utility)

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        if #available(iOS 10.0, *) {
          UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
        }

        DispatchQueue.main.async { [weak self] in
            self?.makeSecure()
        }
        try? FileManager.default.removeItem(at: Self.guardianExportDirectory)

                
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }


  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MarketLinkInbox") {
        MarketLinkInbox.register(with: registrar)
    }

    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterMethodChannel(name: "com.cake_wallet/market_widgets", binaryMessenger: messenger)
        .setMethodCallHandler { call, result in
            let configuring = call.method == "configure"
            guard configuring || call.method == "publish" else { return result(FlutterMethodNotImplemented) }
            guard let json = call.arguments as? String, let data = json.data(using: .utf8),
                  data.count <= (configuring ? 8192 : 131072) else {
                return result(FlutterError(code: "market_data", message: "Invalid market data", details: nil))
            }
            // File coordination can wait for an extension process. Keep that
            // work off the UI thread, preserving Flutter message order.
            Self.marketWriter.async {
                for attempt in 0..<3 {
                    do {
                        let reload: Bool
                        if configuring {
                            reload = try MarketAccess.write(data)
                        } else {
                            try MarketCache.write(data)
                            reload = true
                        }
                        DispatchQueue.main.async {
                            if reload {
                                for kind in ["CakePrice", "CakeAssetPrice", "CakeWatchlist"] {
                                    WidgetCenter.shared.reloadTimelines(ofKind: kind)
                                }
                            }
                            result(nil)
                        }
                        return
                    } catch MarketStoreError.busy where attempt < 2 {
                        continue
                    } catch {
                        DispatchQueue.main.async {
                            result(FlutterError(code: configuring ? "market_config" : "market_cache",
                                                message: "Cannot update shared market data", details: nil))
                        }
                        return
                    }
                }
            }
        }

    FlutterMethodChannel(name: "com.cake_wallet/guardians", binaryMessenger: messenger)
        .setMethodCallHandler { [weak self] call, result in
            guard let self = self else { return result(Self.guardianError) }
            self.handleGuardianCall(call, result: result)
        }

      let legacyMigrationChannel = FlutterMethodChannel(
                name: "com.cakewallet.cakewallet/legacy_wallet_migration",
                binaryMessenger: messenger)
            legacyMigrationChannel.setMethodCallHandler({
                (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in

                switch call.method {
                case "decrypt":
                    guard let args = call.arguments as? Dictionary<String, Any>,
                          let data = args["bytes"] as? FlutterStandardTypedData,
                          let key = args["key"] as? String,
                          let salt = args["salt"] as? String else {
                        result(nil)
                        return
                    }

                    let content = decrypt(data: data.data, key: key, salt: salt)
                    result(content)
                case "read_user_defaults":
                    guard let args = call.arguments as? Dictionary<String, Any>,
                          let key = args["key"] as? String,
                          let type = args["type"] as? String else {
                        result(nil)
                        return
                    }

                    var value: Any?

                    switch (type) {
                    case "string":
                        value = UserDefaults.standard.string(forKey: key)
                    case "int":
                        value = UserDefaults.standard.integer(forKey: key)
                    case "bool":
                        value = UserDefaults.standard.bool(forKey: key)
                    default:
                        break
                    }

                    result(value)
                default:
                    result(FlutterMethodNotImplemented)
                }
            })

            let utilsChannel = FlutterMethodChannel(
                name: "com.cake_wallet/native_utils",
                binaryMessenger: messenger)
            utilsChannel.setMethodCallHandler({ [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
                switch call.method {
                case "sec_random":
                    guard let args = call.arguments as? Dictionary<String, Any>,
                          let count = args["count"] as? Int else {
                        result(nil)
                        return
                    }

                    result(secRandom(count: count))

                case "setIsAppSecure":
                    guard let args = call.arguments as? Dictionary<String, Bool>,
                        let isAppSecure = args["isAppSecure"] else {
                        result(nil)
                        return
                    }

                    if isAppSecure {
                         self?.textField.isSecureTextEntry = true
                    } else {
                        self?.textField.isSecureTextEntry = false
                    }

                    result(nil)

                case "keychain_read_status":
                    guard let args = call.arguments as? Dictionary<String, Any>,
                          let key = args["key"] as? String else {
                        result(nil)
                        return
                    }

                    result(keychainReadStatus(key: key))

                case "is_on_phone_call":
                    result(self?.phoneCallStatus.isOnPhoneCall ?? false)
                default:
                    result(FlutterMethodNotImplemented)
                }
            })

            FlutterEventChannel(name: "com.cake_wallet/phone_call_status", binaryMessenger: messenger)
                .setStreamHandler(phoneCallStatus)
  }
    
    private var textField = UITextField()
    private let phoneCallStatus = PhoneCallStatusStreamHandler()
    private let guardianQueue = DispatchQueue(label: "com.cake_wallet.guardians")
    private var guardianPicker: GuardianDocumentPicker?
    private static let guardianError = FlutterError(
        code: "guardian_storage", message: "Could not access protected guardian data.", details: nil)
    private static var guardianExportDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("cake-guardian-exports", isDirectory: true)
    }

    private func handleGuardianCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "protectBackupWork":
            guard let path = call.arguments as? String else { return result(Self.guardianError) }
            var directory = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path + "/"
            guard directory.path.hasPrefix(home),
                  directory.deletingLastPathComponent().lastPathComponent == "~_BACKUP_WORK",
                  directory.lastPathComponent.hasPrefix("operation-") else {
                return result(Self.guardianError)
            }
            do {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                result(nil)
            } catch { result(Self.guardianError) }
        case "protectArchive":
            // Complete file protection and no iCloud/iTunes backup for the
            // wallet's Guardian archive. Only that file name inside the sandbox.
            guard let path = call.arguments as? String else { return result(Self.guardianError) }
            var file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path + "/"
            guard file.path.hasPrefix(home), file.lastPathComponent == "guardians.enc" else {
                return result(Self.guardianError)
            }
            do {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try file.setResourceValues(values)
                result(nil)
            } catch { result(Self.guardianError) }
        case "seal":
            guard let data = (call.arguments as? FlutterStandardTypedData)?.data,
                  !data.isEmpty, data.count <= 1024 * 1024 else { return result(Self.guardianError) }
            // Always the current key; sealing uses only its public key.
            guardianQueue.async {
                let output = Self.guardianCrypt(data, sealing: true, key: .current, context: nil)
                DispatchQueue.main.async {
                    if let output = output { result(FlutterStandardTypedData(bytes: output)) }
                    else { result(Self.guardianError) }
                }
            }
        case "open":
            // The current key needs no prompt: Cake's own authentication gates the screen.
            guard let data = (call.arguments as? FlutterStandardTypedData)?.data,
                  !data.isEmpty, data.count <= 1024 * 1024 else { return result(Self.guardianError) }
            guardianQueue.async {
                let output = Self.guardianCrypt(data, sealing: false, key: .current, context: nil)
                DispatchQueue.main.async {
                    if let output = output { result(FlutterStandardTypedData(bytes: output)) }
                    else { result(Self.guardianError) }
                }
            }
        case "openLegacy":
            // An archive sealed by the first key, which requires the device owner.
            // Dart seals it again with the current key right after.
            guard let data = (call.arguments as? FlutterStandardTypedData)?.data,
                  !data.isEmpty, data.count <= 1024 * 1024 else { return result(Self.guardianError) }
            Self.guardianAuthentication { [queue = guardianQueue] context in
                guard let context = context else { return result(Self.guardianError) }
                queue.async {
                    let output = Self.guardianCrypt(data, sealing: false, key: .legacy, context: context)
                    DispatchQueue.main.async {
                        if let output = output { return result(FlutterStandardTypedData(bytes: output)) }
                        // A context the system no longer accepts must not be reused.
                        Self.endGuardianSession()
                        result(Self.guardianError)
                    }
                }
            }
        case "retireLegacyKey":
            // Dart calls this once no archive sealed by the first key is left.
            guardianQueue.async {
                let status = SecItemDelete(Self.guardianKeyQuery(.legacy) as CFDictionary)
                DispatchQueue.main.async {
                    if status == errSecSuccess || status == errSecItemNotFound { result(nil) }
                    else { result(Self.guardianError) }
                }
            }
        case "wipe":
            guardianQueue.async {
                DispatchQueue.main.async { Self.endGuardianSession() }
                let statuses = [GuardianKey.legacy, .current].map {
                    SecItemDelete(Self.guardianKeyQuery($0) as CFDictionary)
                }
                DispatchQueue.main.async {
                    try? FileManager.default.removeItem(at: Self.guardianExportDirectory)
                    if statuses.allSatisfy({ $0 == errSecSuccess || $0 == errSecItemNotFound }) {
                        result(nil)
                    } else {
                        result(Self.guardianError)
                    }
                }
            }
        case "authorize":
            Self.authorizeGuardianAccess { allowed in result(allowed) }
        case "stage", "removeStage", "import", "download":
            // Exports need only Cake's own authentication of the Guardians screen.
            guard #available(iOS 14.0, *) else { return result(Self.guardianError) }
            handleGuardianDocument(call, result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private static func authorizeGuardianAccess(_ completion: @escaping (Bool) -> Void) {
        guardianAuthentication { completion($0 != nil) }
    }

    // One device owner authentication, for the two steps that still ask:
    // sending a Guardian to Cupcake ('authorize') and opening an archive sealed
    // by the first key ('openLegacy', once, before it is sealed again). Both
    // reuse it instead of prompting twice. It ends when the app goes to the
    // background, after five minutes at most, and on a duress wipe.
    // Main thread only.
    private static var guardianSession: (context: LAContext, since: Date)?
    private static var guardianWaiting: [(LAContext?) -> Void]?
    private static var guardianObserver: NSObjectProtocol?
    private static let guardianSessionLifetime: TimeInterval = 300

    private static func guardianAuthentication(_ completion: @escaping (LAContext?) -> Void) {
        if let session = guardianSession,
           Date().timeIntervalSince(session.since) < guardianSessionLifetime {
            return completion(session.context)
        }
        endGuardianSession()
        // Concurrent requests share one prompt.
        if guardianWaiting != nil { guardianWaiting?.append(completion); return }
        guardianWaiting = [completion]
        if guardianObserver == nil {
            guardianObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) { _ in Self.endGuardianSession() }
        }
        whenActive {
            let context = LAContext()
            let reason = "Access your Guardians"
            context.localizedReason = reason
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            DispatchQueue.main.async {
                if success {
                    guardianSession = (context, Date())
                } else {
                    context.invalidate()
                }
                let waiting = guardianWaiting ?? []
                guardianWaiting = nil
                waiting.forEach { $0(success ? context : nil) }
            }
            }
        }
    }

    /// Runs [action] once the app is active. iOS refuses an authentication
    /// started while the app is still inactive, for example right after the
    /// Cake PIN's own Face ID sheet closes, and reports it as a failure.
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

    private static func endGuardianSession() {
        guardianSession?.context.invalidate()
        guardianSession = nil
    }

    /// The Secure Enclave keys that seal the Guardian archive (one per app,
    /// shared by every wallet's archive). The Dart side names them by the first
    /// byte of the file: 0x47 legacy, 0x48 current.
    private enum GuardianKey {
        /// `.userPresence` and `WhenPasscodeSet`: Face ID or the passcode at
        /// every use, deleted by iOS with the passcode. Only opened, to migrate.
        case legacy
        /// `WhenUnlockedThisDeviceOnly`, `.privateKeyUsage` only: no prompt,
        /// never in a backup, kept whether or not a passcode is set (as the
        /// cake_multisig share key). Cake's own authentication gates the screen.
        case current

        var tag: Data {
            Data((self == .legacy
                ? "com.cake_wallet.guardians.archive.v1"
                : "com.cake_wallet.guardians.archive.v2").utf8)
        }
    }

    // The simulator has no Secure Enclave: there the current key is a software
    // key with the same accessibility, as in cake_multisig.
    private static var guardianSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    private static func guardianKeyQuery(_ which: GuardianKey) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: which.tag
        ]
        if which == .legacy || !guardianSimulator {
            query[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        }
        return query
    }

    private static func guardianCrypt(
        _ data: Data, sealing: Bool, key which: GuardianKey, context: LAContext?
    ) -> Data? {
        // Nothing is ever sealed with the legacy key again.
        if sealing && which == .legacy { return nil }
        var query = guardianKeyQuery(which)
        query[kSecReturnRef as String] = true
        if let context = context { query[kSecUseAuthenticationContext as String] = context }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        let key: SecKey
        if status == errSecSuccess, let item = item, CFGetTypeID(item) == SecKeyGetTypeID() {
            key = item as! SecKey
        } else if status == errSecItemNotFound, sealing {
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                guardianSimulator ? [] : [.privateKeyUsage], nil
            ) else { return nil }
            var attributes: [String: Any] = [
                kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeySizeInBits as String: 256,
                kSecPrivateKeyAttrs as String: [
                    kSecAttrIsPermanent as String: true,
                    kSecAttrApplicationTag as String: GuardianKey.current.tag,
                    kSecAttrAccessControl as String: access
                ]
            ]
            if !guardianSimulator {
                attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
            }
            guard let created = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
                return nil
            }
            key = created
        } else {
            return nil
        }
        let algorithm = SecKeyAlgorithm.eciesEncryptionCofactorVariableIVX963SHA256AESGCM
        if sealing {
            guard let publicKey = SecKeyCopyPublicKey(key),
                  SecKeyIsAlgorithmSupported(publicKey, .encrypt, algorithm) else { return nil }
            return SecKeyCreateEncryptedData(publicKey, algorithm, data as CFData, nil) as Data?
        }
        guard SecKeyIsAlgorithmSupported(key, .decrypt, algorithm) else { return nil }
        return SecKeyCreateDecryptedData(key, algorithm, data as CFData, nil) as Data?
    }

    @available(iOS 14.0, *)
    private func handleGuardianDocument(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "removeStage" {
            if let token = call.arguments as? String, let uuid = UUID(uuidString: token) {
                try? FileManager.default.removeItem(at: Self.guardianExportDirectory
                    .appendingPathComponent(uuid.uuidString, isDirectory: true))
            }
            return result(nil)
        }
        guard guardianPicker == nil else { return result(Self.guardianError) }
        var stageDirectory: URL?
        do {
            var staged: URL?
            if call.method != "import" {
                guard let args = call.arguments as? [String: Any],
                      let data = (args["bytes"] as? FlutterStandardTypedData)?.data,
                      data.count <= 1024 * 1024,
                      let name = args["name"] as? String,
                      name.range(of: #"^guardian-[0-9]{1,3}\.(cake|png)$"#, options: .regularExpression) != nil
                else { return result(Self.guardianError) }
                let token = UUID().uuidString
                let directory = Self.guardianExportDirectory.appendingPathComponent(token, isDirectory: true)
                stageDirectory = directory
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete])
                let url = directory.appendingPathComponent(name)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                staged = url
                if call.method == "stage" { return result(["path": url.path, "token": token]) }
            }
            let picker: UIDocumentPickerViewController
            if let staged = staged {
                picker = UIDocumentPickerViewController(forExporting: [staged], asCopy: true)
            } else {
                picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
                picker.allowsMultipleSelection = true
            }
            guard var presenter = window?.rootViewController else { throw CocoaError(.fileReadUnknown) }
            while let next = presenter.presentedViewController { presenter = next }
            let delegate = GuardianDocumentPicker(isImport: staged == nil) { [weak self] value in
                if let directory = stageDirectory { try? FileManager.default.removeItem(at: directory) }
                self?.guardianPicker = nil
                result(value)
            }
            guard !presenter.isBeingDismissed, presenter.viewIfLoaded?.window != nil else {
                throw CocoaError(.fileReadUnknown)
            }
            guardianPicker = delegate
            picker.delegate = delegate
            presenter.present(picker, animated: true)
        } catch {
            if let directory = stageDirectory { try? FileManager.default.removeItem(at: directory) }
            result(Self.guardianError)
        }
    }
    
private func keyWindow() -> UIWindow? {
    UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.isKeyWindow }
}

private final class GuardianDocumentPicker: NSObject, UIDocumentPickerDelegate {
    let isImport: Bool
    let finish: (Any?) -> Void

    init(isImport: Bool, finish: @escaping (Any?) -> Void) {
        self.isImport = isImport
        self.finish = finish
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard isImport else { return finish(!urls.isEmpty) }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                guard urls.count <= 255 else { throw CocoaError(.fileReadCorruptFile) }
                let shares = try urls.map { url -> FlutterStandardTypedData in
                    guard url.pathExtension.lowercased() == "cake" else { throw CocoaError(.fileReadCorruptFile) }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    var coordinationError: NSError?
                    var bytes: Data?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
                        guard (try? readable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                              let stream = try? FileHandle(forReadingFrom: readable) else { return }
                        defer { try? stream.close() }
                        bytes = try? stream.read(upToCount: 1601)
                    }
                    guard coordinationError == nil, let bytes = bytes, bytes.count <= 1600 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return FlutterStandardTypedData(bytes: bytes)
                }
                DispatchQueue.main.async { self.finish(shares) }
            } catch {
                DispatchQueue.main.async {
                    self.finish(FlutterError(code: "guardian_import", message: "Invalid guardian file.", details: nil))
                }
            }
        }
    }
}

override var window: UIWindow? {
    get { super.window ?? keyWindow() }
    set { super.window = newValue }
}

private func makeSecure() {
    guard let window = self.window ?? keyWindow() else { return }

    if (!window.subviews.contains(textField)) {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: textField.frame.self.width, height: textField.frame.self.height))
        window.addSubview(textField)
        window.layer.superlayer?.addSublayer(textField.layer)

        textField.layer.sublayers?.last?.addSublayer(window.layer)
        textField.leftView = view
        textField.leftViewMode = .always
    }
}

}

// OSStatus of the exact query flutter_secure_storage's iOS `read` runs (cake-tech fork ca897a08:
// no service or access group, synchronizable false, returning data). The plugin discards this
// status and reports every failure as nil. Only the status leaves this function, never the data.
private func keychainReadStatus(key: String) -> Int {
    let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrAccount: key,
        kSecAttrSynchronizable: false,
        kSecReturnData: true,
    ]

    var ref: AnyObject?
    return Int(SecItemCopyMatching(query as CFDictionary, &ref))
}

final class PhoneCallStatusStreamHandler: NSObject, FlutterStreamHandler, CXCallObserverDelegate {
    private let callObserver = CXCallObserver()
    private var eventSink: FlutterEventSink?

    var isOnPhoneCall: Bool {
        callObserver.calls.contains { !$0.hasEnded && ($0.hasConnected || $0.isOutgoing) }
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        callObserver.setDelegate(self, queue: nil)
        events(isOnPhoneCall)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        callObserver.setDelegate(nil, queue: nil)
        eventSink = nil
        return nil
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        eventSink?(isOnPhoneCall)
    }
}


// uni_links' legacy application callbacks do not receive all UIScene URL events.
// Keep widget links pending until Dart has installed its authenticated router.
private final class MarketLinkInbox: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
    private let channel: FlutterMethodChannel
    private var pending: String?
    init(_ channel: FlutterMethodChannel) { self.channel = channel }
    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "com.cake_wallet/market_links", binaryMessenger: registrar.messenger())
        let inbox = MarketLinkInbox(channel)
        registrar.addMethodCallDelegate(inbox, channel: channel)
        registrar.addSceneDelegate(inbox)
    }
    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "take" else { return result(FlutterMethodNotImplemented) }
        let url = pending; pending = nil; result(url)
    }
    private func receive(_ contexts: Set<UIOpenURLContext>) -> Bool {
        guard let url = contexts.map(\.url).first(where: { $0.scheme == "cakewallet" && $0.host == "market" }),
              url.absoluteString.utf8.count <= 512 else { return false }
        pending = url.absoluteString
        channel.invokeMethod("ready", arguments: nil)
        return true
    }
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
        receive(connectionOptions?.urlContexts ?? [])
    }
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
        receive(URLContexts)
    }
}
