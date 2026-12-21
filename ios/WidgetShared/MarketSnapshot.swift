import Foundation
import Darwin

/// A public market quote. Timestamps are Unix seconds and percentage changes
/// are expressed in percentage points. Missing fields mean unavailable data.
public struct MarketAsset: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let symbol: String
    public let price: Double?
    public let updatedAt: Double?
    public let failed: Bool
    public let change24h: Double?
    public let history: [Double]?

    public init(id: String, symbol: String, price: Double?, updatedAt: Double?, failed: Bool,
                change24h: Double? = nil, history: [Double]? = nil) {
        self.id = id
        self.symbol = symbol
        self.price = price
        self.updatedAt = updatedAt
        self.failed = failed
        self.change24h = change24h
        self.history = history
    }

    public func stale(at date: Date) -> Bool {
        guard let updatedAt, price != nil else { return true }
        let age = date.timeIntervalSince1970 - updatedAt
        return failed || !age.isFinite || age < -60 || age >= 900
    }

    fileprivate var valid: Bool {
        !id.isEmpty && id.utf8.count <= 128 && !symbol.isEmpty && symbol.utf8.count <= 64 &&
            (price.map { $0.isFinite && $0 > 0 } ?? true) &&
            (updatedAt.map { $0.isFinite && $0 > 0 } ?? true) &&
            (change24h?.isFinite ?? true) &&
            (history.map { $0.count <= 96 && $0.allSatisfy { $0.isFinite && $0 > 0 } } ?? true)
    }

    fileprivate func merging(_ previous: MarketAsset?) -> MarketAsset {
        guard let previous, let oldPrice = previous.price else { return self }
        if price == nil {
            if !failed { return previous }
            return MarketAsset(id: id, symbol: symbol, price: oldPrice, updatedAt: previous.updatedAt,
                               failed: true, change24h: previous.change24h, history: previous.history)
        }
        // A late response cannot replace a newer quote.
        if (previous.updatedAt ?? 0) > (updatedAt ?? 0) { return previous }
        return self
    }
}

/// Version-one App Group payload. Include only public quote data.
public struct MarketSnapshot: Codable, Equatable, Sendable {
    public let version: Int
    public let fiat: String
    public let mode: String
    public let assets: [MarketAsset]

    public init(version: Int = 1, fiat: String, mode: String, assets: [MarketAsset]) {
        self.version = version
        self.fiat = fiat
        self.mode = mode
        self.assets = assets
    }

    public static let empty = MarketSnapshot(fiat: "USD", mode: "disabled", assets: [])
    public var visibleAssets: [MarketAsset] { mode == "disabled" ? [] : assets }

    func checked() throws -> MarketSnapshot {
        guard version == 1, Self.validFiat(fiat),
              ["enabled", "torOnly", "disabled"].contains(mode),
              assets.count <= 50, Set(assets.map(\.id)).count == assets.count,
              assets.allSatisfy(\.valid) else { throw MarketStoreError.invalidSnapshot }
        return mode == "disabled" ? MarketSnapshot(fiat: fiat, mode: mode, assets: []) : self
    }

    static func validFiat(_ value: String) -> Bool {
        (3...6).contains(value.utf8.count) && value.utf8.allSatisfy { (65...90).contains($0) }
    }
}

public enum MarketStoreError: Error, Equatable {
    case unavailable, busy, invalidSnapshot, obsoleteConfiguration
}

/// One writer at a time across the host and its extensions. Do network work
/// outside the store. Run writes on a background queue and retry busy writes.
public struct MarketSnapshotStore: Sendable {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("market-v1.json") }
    private static let byteLimit = 131072

    /// Supply an existing directory shared by all participants.
    public init(directory: URL) {
        self.directory = directory
    }

    public init(appGroup: String) throws {
        guard let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
        ) else { throw MarketStoreError.unavailable }
        self.init(directory: directory)
    }

    /// The last complete snapshot, or nil before the first publication.
    public func read() throws -> MarketSnapshot? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.byteLimit + 1),
              data.count <= Self.byteLimit else { throw MarketStoreError.invalidSnapshot }
        return try JSONDecoder().decode(MarketSnapshot.self, from: data).checked()
    }

    /// Replace the catalogue. For the same mode and fiat, unavailable quotes
    /// retain their previous value and age and are marked stale.
    public func publish(_ value: MarketSnapshot) throws {
        _ = try withLock { try save(value, replacing: true) }
    }

    /// Merge refreshed assets only. Refuses a stale mode or currency.
    @discardableResult
    public func update(_ value: MarketSnapshot) throws -> MarketSnapshot {
        try withLock { try save(value, replacing: false) }
    }

    // Lock a stable sibling file. Atomic replacement changes the data inode.
    func withLock<T>(_ body: () throws -> T) throws -> T {
        let path = directory.appendingPathComponent("market-v1.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw MarketStoreError.unavailable }
        defer { close(fd) }
        let deadline = DispatchTime.now() + .milliseconds(50)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { throw MarketStoreError.unavailable }
            guard DispatchTime.now() < deadline else { throw MarketStoreError.busy }
            usleep(1000)
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    @discardableResult
    func save(_ incoming: MarketSnapshot, replacing: Bool) throws -> MarketSnapshot {
        let value = try incoming.checked()
        let previous = try? read()
        let matching = previous?.fiat == value.fiat && previous?.mode == value.mode
        if !replacing && !matching { throw MarketStoreError.obsoleteConfiguration }
        let existing = matching ? (previous?.visibleAssets ?? []) : []
        let byID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        var rows = value.visibleAssets.map { $0.merging(byID[$0.id]) }
        if !replacing {
            let changes = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            let additions = rows.filter { byID[$0.id] == nil }
            let retained = existing.map { changes[$0.id] ?? $0 }
            guard additions.count + retained.count <= 50 else { throw MarketStoreError.invalidSnapshot }
            rows = retained + additions
        }
        let merged = MarketSnapshot(fiat: value.fiat, mode: value.mode, assets: rows)
        let data = try JSONEncoder().encode(merged)
        guard data.count <= Self.byteLimit else { throw MarketStoreError.invalidSnapshot }
        try Self.replace(data, at: file)
        return merged
    }

    static func replace(_ data: Data, at url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
        var target = url
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try target.setResourceValues(flags)
    }
}
