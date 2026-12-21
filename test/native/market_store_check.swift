import Foundation

/// Runs against temporary files. Four separate processes exercise the same
/// lock used by the app and each of its widget extension processes.
@main enum MarketStoreChecks {
    private static func quote(_ name: String, _ price: Double, _ time: Double) -> MarketAsset {
        MarketAsset(id: "crypto." + name, symbol: name, price: price, updatedAt: time,
                    failed: false, change24h: 2, history: [1, 2, 3])
    }

    private static func batch(_ assets: [MarketAsset]) -> MarketSnapshot {
        MarketSnapshot(fiat: "USD", mode: "enabled", assets: assets)
    }

    private static func check(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    private static func rejects(_ error: MarketStoreError, _ operation: () throws -> Void) throws {
        do {
            try operation()
            preconditionFailure("Expected \(error)")
        } catch let actual as MarketStoreError {
            precondition(actual == error)
        }
    }

    private static func runWriter(_ dir: URL, symbol: String) throws {
        let store = MarketSnapshotStore(directory: dir)
        for turn in 1...40 {
            for attempt in 0..<8 {
                do {
                    try store.update(batch([quote(symbol, Double(turn), 10_000 + Double(turn))]))
                    break
                } catch MarketStoreError.busy where attempt < 7 {
                    continue
                }
            }
        }
    }

    static func main() throws {
        if CommandLine.arguments.count == 3 {
            try runWriter(URL(fileURLWithPath: CommandLine.arguments[1]), symbol: CommandLine.arguments[2])
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MarketSnapshotStore(directory: dir)
        let cache = MarketCache(store: store)
        let config = MarketAccess(fiat: "USD", mode: "enabled", apiKey: "test")
        let xmr = quote("XMR", 101, 1000)
        let btc = quote("BTC", 102, 1000)
        let both = batch([xmr, btc])
        try check(store.read() == nil, "No synthetic data before the first publication")
        try check(cache.configure(config), "First configuration must take effect")
        try cache.publish(both)
        let first = try cache.context()
        try check(!cache.configure(config), "Repeated policy updates must not rotate the revision")
        try check(cache.context().access == first.access, "Stable revision")
        try rejects(.invalidSnapshot) { try store.publish(batch([xmr, xmr])) }
        try rejects(.invalidSnapshot) { try store.publish(batch([quote("BAD", 0, 1000)])) }
        try rejects(.invalidSnapshot) { try store.publish(batch((0...50).map { quote("\($0)", 1, 1) })) }
        try rejects(.invalidSnapshot) {
            try cache.configure(MarketAccess(fiat: "usd", mode: "enabled", apiKey: ""))
        }
        try rejects(.obsoleteConfiguration) {
            try cache.publish(MarketSnapshot(fiat: "EUR", mode: "enabled", assets: [xmr]))
        }
        try check(store.read() == both, "Rejected writes must not erase the last good record")
        let pending = MarketAsset(id: xmr.id, symbol: "XMR", price: nil, updatedAt: nil, failed: false)
        try cache.publish(batch([pending, btc]))
        try check(store.read() == both, "Catalogue publication must preserve quote history")
        let newer = quote("XMR", 201, 2000)
        let other = quote("BTC", 202, 2000)
        _ = try cache.commit([newer], from: first)
        _ = try cache.commit([other], from: first)
        let refreshed = batch([newer, other])
        try check(store.read() == refreshed, "Independent extension results must coexist")
        let failed = MarketAsset(id: xmr.id, symbol: "XMR", price: nil, updatedAt: nil, failed: true)
        try check(cache.commit([failed], from: first) == refreshed, "Late failure must not mark new data stale")
        try check(store.update(both) == refreshed, "Out-of-order responses cannot roll back quotes")
        let latest = try cache.context()
        let stale = try cache.commit([failed], from: latest).assets[0]
        check(stale.failed && stale.price == newer.price && stale.history == newer.history &&
              stale.updatedAt == newer.updatedAt, "Error retains the actual quote age")
        for mode in ["torOnly", "disabled"] {
            try cache.configure(MarketAccess(fiat: "USD", mode: mode, apiKey: "discard"))
            let restricted = try cache.context()
            check(restricted.access.apiKey.isEmpty && restricted.snapshot.assets.isEmpty,
                  "Restricted modes clear direct access")
            try check(cache.commit([newer], from: first) == restricted.snapshot,
                      "Earlier direct requests cannot override policy")
        }
        try cache.configure(config)
        try check(cache.commit([newer], from: first).assets.isEmpty,
                  "An enabled-disabled-enabled sequence must invalidate older work")
        try cache.publish(both)
        try store.withLock {
            try rejects(.busy) { try store.publish(batch([])) }
        }
        let symbols = ["ONE", "TWO", "THREE", "FOUR"]
        let writers = try symbols.map { symbol -> Process in
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = [dir.path, symbol]
            try child.run()
            return child
        }
        for writer in writers {
            writer.waitUntilExit()
            check(writer.terminationStatus == 0, "Writer failed")
        }
        let combined = try cache.context().snapshot.assets
        check(combined.count == 6 && combined.prefix(2).elementsEqual(both.assets), "Catalogue order changed")
        for symbol in symbols {
            check(combined.contains(quote(symbol, 40, 10040)), "A concurrent write was lost")
        }
        try Data(repeating: 0, count: 131073).write(to: dir.appendingPathComponent("market-v1.json"))
        try rejects(.invalidSnapshot) { _ = try store.read() }
        try cache.publish(both)
        try check(store.read() == both, "A fresh catalogue can replace unreadable data")
        print("Market store checks passed including 160 writes across four processes")
    }
}
