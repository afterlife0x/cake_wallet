import Foundation
import CoreFoundation

/// The price service is available only to the client and its widget extension.
/// Wallet data and signing keys have no representation in this record.
struct MarketAccess: Codable, Equatable, Sendable {
    let fiat: String
    let mode: String
    let apiKey: String
    var revision: UUID?

    static func read() -> MarketAccess? {
        try? MarketCache.shared.context().access
    }

    @discardableResult
    static func write(_ data: Data) throws -> Bool {
        guard data.count <= 8192 else { throw MarketStoreError.invalidSnapshot }
        return try MarketCache.shared.configure(JSONDecoder().decode(Self.self, from: data))
    }

    var empty: MarketSnapshot { MarketSnapshot(fiat: fiat, mode: mode, assets: []) }

    func matches(_ snapshot: MarketSnapshot) -> Bool {
        snapshot.fiat == fiat && snapshot.mode == mode
    }
}

struct MarketCache: Sendable {
    struct Context: Sendable {
        let access: MarketAccess
        let snapshot: MarketSnapshot
    }

    let store: MarketSnapshotStore
    private var service: URL { store.directory.appendingPathComponent("market-service-v1.json") }

    static var shared: Self {
        get throws {
            guard let group = Bundle.main.object(forInfoDictionaryKey: "CakeWidgetAppGroup") as? String,
                  !group.isEmpty else { throw MarketStoreError.unavailable }
            return Self(store: try MarketSnapshotStore(appGroup: group))
        }
    }

    static func read() -> MarketSnapshot {
        (try? shared.context().snapshot) ?? .empty
    }

    static func write(_ data: Data) throws {
        guard data.count <= 131072 else { throw MarketStoreError.invalidSnapshot }
        try shared.publish(JSONDecoder().decode(MarketSnapshot.self, from: data))
    }

    private func access() throws -> MarketAccess {
        let file = try FileHandle(forReadingFrom: service)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 32769), data.count <= 32768 else {
            throw MarketStoreError.invalidSnapshot
        }
        let value = try JSONDecoder().decode(MarketAccess.self, from: data)
        _ = try value.empty.checked()
        guard value.apiKey.utf8.count <= 4096,
              value.mode == "enabled" || value.apiKey.isEmpty else { throw MarketStoreError.invalidSnapshot }
        return value
    }

    private func snapshot(for config: MarketAccess) -> MarketSnapshot {
        guard config.mode != "disabled", let current = try? store.read(),
              config.matches(current) else { return config.empty }
        return current
    }

    func context() throws -> Context {
        try store.withLock {
            let config = try access()
            return Context(access: config, snapshot: snapshot(for: config))
        }
    }

    @discardableResult
    func configure(_ proposed: MarketAccess) throws -> Bool {
        _ = try proposed.empty.checked()
        guard proposed.apiKey.utf8.count <= 4096 else { throw MarketStoreError.invalidSnapshot }
        let next = MarketAccess(fiat: proposed.fiat, mode: proposed.mode,
                                apiKey: proposed.mode == "enabled" ? proposed.apiKey : "",
                                revision: UUID())
        return try store.withLock {
            let old = try? access()
            let reset = old?.fiat != next.fiat || old?.mode != next.mode
            if !reset && old?.apiKey == next.apiKey && old?.revision != nil { return false }
            // Write the policy first. If interrupted, a mismatched old file stays hidden.
            try MarketSnapshotStore.replace(JSONEncoder().encode(next), at: service)
            if reset { try store.save(next.empty, replacing: true) }
            return true
        }
    }

    func publish(_ value: MarketSnapshot) throws {
        try store.withLock {
            guard try access().matches(value) else { throw MarketStoreError.obsoleteConfiguration }
            _ = try store.save(value, replacing: true)
        }
    }

    /// Commit only the requested quotes. A second widget may have refreshed
    /// another asset while this request was waiting for its network response.
    func commit(_ quotes: [MarketAsset], from start: Context) throws -> MarketSnapshot {
        try store.withLock {
            let config = try access()
            let latest = snapshot(for: config)
            guard config.mode == "enabled", config == start.access else { return latest }
            let changed = quotes.filter { quote in
                let before = start.snapshot.assets.first { $0.id == quote.id }
                let current = latest.assets.first { $0.id == quote.id }
                if before != nil && current == nil { return false }
                if quote.failed && before != current { return false }
                return quote != before && quote != current
            }
            guard !changed.isEmpty else { return latest }
            let patch = MarketSnapshot(fiat: config.fiat, mode: config.mode, assets: changed)
            if latest.assets.isEmpty {
                return try store.save(patch, replacing: true)
            }
            return try store.save(patch, replacing: false)
        }
    }
}

enum MarketFeed {
    static let defaultIDs = ["crypto.XMR", "crypto.BTC", "crypto.ETH", "crypto.LTC", "crypto.SOL", "crypto.ZEC"]

    static func validID(_ id: String) -> Bool {
        guard id.hasPrefix("crypto."), (8...39).contains(id.utf8.count) else { return false }
        return id.utf8.dropFirst(7).allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func selection(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for id in ids.isEmpty ? defaultIDs : ids {
            guard validID(id), seen.insert(id).inserted else { continue }
            result.append(id)
            if result.count == 6 { break }
        }
        return result
    }

    static func refresh(ids: [String], force: Bool = false) async -> MarketSnapshot {
        guard let cache = try? MarketCache.shared, let start = try? cache.context() else { return .empty }
        guard start.access.mode == "enabled" else { return start.snapshot }
        let requested = selection(ids)
        guard !requested.isEmpty else { return start.snapshot }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 16
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let updated = await load(ids: requested, cached: start.snapshot, access: start.access,
                                 session: session, force: force)
        guard !Task.isCancelled else { return MarketCache.read() }
        let quotes = updated.assets.filter { requested.contains($0.id) }
        return (try? cache.commit(quotes, from: start)) ?? MarketCache.read()
    }

    static func load(ids: [String], cached: MarketSnapshot, access: MarketAccess,
                     session: URLSession, force: Bool = false, now: Date = Date()) async -> MarketSnapshot {
        let base = access.matches(cached) ? cached : access.empty
        guard access.mode != "disabled" else { return MarketSnapshot(version: 1, fiat: access.fiat, mode: "disabled", assets: []) }
        // Tor traffic continues through Cake's existing Tor connection only.
        guard access.mode == "enabled" else { return MarketSnapshot(version: 1, fiat: access.fiat, mode: access.mode, assets: base.assets) }
        let requested = selection(ids)
        let refreshed = await withTaskGroup(of: MarketAsset.self) { group in
            for id in requested {
                let old = base.assets.first { $0.id == id }
                group.addTask {
                    if !force, let old, !old.stale(at: now), let time = old.updatedAt,
                       now.timeIntervalSince1970 - time < 60 { return old }
                    return await fetch(id: id, previous: old, access: access, session: session, now: now)
                }
            }
            // Task completion order varies with latency. Keep the requested
            // display order stable, including when some quotes came from cache.
            var result: [String: MarketAsset] = [:]
            for await item in group { result[item.id] = item }
            return requested.compactMap { result[$0] }
        }
        var assets = refreshed
        assets.append(contentsOf: base.assets.filter { !requested.contains($0.id) })
        return MarketSnapshot(version: 1, fiat: access.fiat, mode: access.mode, assets: Array(assets.prefix(50)))
    }
    private static func request(id: String, access: MarketAccess, history: Bool, session: URLSession, now: Date) async throws -> [(Double, Double)] {
        var url = URLComponents(string: "https://prices.cakewallet.com/v3/rates")!
        var query = [URLQueryItem(name: "base", value: id), URLQueryItem(name: "quote", value: "fiat.\(access.fiat)")]
        if history {
            query += [URLQueryItem(name: "start", value: String(Int(now.timeIntervalSince1970) - 87300)),
                      URLQueryItem(name: "end", value: String(Int(now.timeIntervalSince1970))),
                      URLQueryItem(name: "interval", value: "900")]
        }
        url.queryItems = query
        var request = URLRequest(url: url.url!); request.timeoutInterval = 8
        request.setValue(access.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode), data.count <= 131072 else {
            throw URLError(.badServerResponse)
        }
        return try parse(data, now: now)
    }
    static func parse(_ data: Data, now: Date) throws -> [(Double, Double)] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
        let points = results.compactMap { key, raw -> (Double, Double)? in
            guard var time = Double(key), time.isFinite else { return nil }
            if time > 100_000_000_000 { time /= 1000 }
            let price: Double?
            if let string = raw as? String { price = Double(string) }
            else if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { price = number.doubleValue }
            else { price = nil }
            guard let price, price.isFinite, price > 0, time > 0, time <= now.timeIntervalSince1970 + 60 else { return nil }
            return (time, price)
        }.sorted { $0.0 < $1.0 }
        guard !points.isEmpty else { throw URLError(.cannotParseResponse) }
        return points
    }
    static func fetch(id: String, previous: MarketAsset?, access: MarketAccess, session: URLSession, now: Date) async -> MarketAsset {
        let symbol = String(id.dropFirst("crypto.".count))
        async let historyResult = try? request(id: id, access: access, history: true, session: session, now: now)
        async let latestResult = try? request(id: id, access: access, history: false, session: session, now: now)
        let (history, latest) = await (historyResult, latestResult)
        guard let point = latest?.last else {
            return MarketAsset(id: id, symbol: symbol, price: previous?.price, updatedAt: previous?.updatedAt,
                               failed: true, change24h: previous?.change24h, history: previous?.history)
        }
        let baseline = now.timeIntervalSince1970 - 86400
        let old = history?.last { $0.0 <= baseline && $0.0 >= baseline - 900 }
        let change = old.map { (point.1 / $0.1 - 1) * 100 }.flatMap { $0.isFinite ? $0 : nil }
        var sparkline: [Double]? = nil
        if let history, history.count >= 2 {
            let step = max(1, Int(ceil(Double(history.count) / 24)))
            sparkline = stride(from: 0, to: history.count, by: step).map { history[$0].1 }
            sparkline?.append(point.1)
        }
        return MarketAsset(id: id, symbol: symbol, price: point.1, updatedAt: point.0, failed: false,
                           change24h: change, history: sparkline)
    }
}
