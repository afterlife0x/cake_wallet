import Foundation

@main enum MarketSnapshotTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 20_000)
        let good = MarketAsset(id: "crypto.XMR", symbol: "XMR", price: 123, updatedAt: 19_999, failed: false)
        precondition(!good.stale(at: now))
        precondition(good.stale(at: now.addingTimeInterval(900)))
        let failed = MarketAsset(id: good.id, symbol: good.symbol, price: good.price, updatedAt: good.updatedAt, failed: true)
        precondition(failed.stale(at: now), "A failed refresh cannot look current")
        let missing = MarketAsset(id: good.id, symbol: good.symbol, price: nil, updatedAt: nil, failed: true)
        precondition(missing.stale(at: now))
        let disabled = MarketSnapshot(version: 1, fiat: "USD", mode: "disabled", assets: [good])
        precondition(disabled.visibleAssets.isEmpty, "Disabled mode must hide even a populated cache")
        let roundTrip = try JSONDecoder().decode(MarketSnapshot.self, from: JSONEncoder().encode(disabled))
        precondition(roundTrip.visibleAssets.isEmpty)
        let data = Data(#"{"version":1,"fiat":"USD","mode":"enabled","assets":[{"id":"crypto.XMR","symbol":"XMR","price":null,"updatedAt":null,"failed":true}]}"#.utf8)
        let decoded = try JSONDecoder().decode(MarketSnapshot.self, from: data)
        precondition(decoded.assets.first?.price == nil, "Unavailable rates must not become zero")
        precondition(decoded.assets.first?.change24h == nil, "Missing history must not become zero change")
        print("Market snapshot tests passed")
    }
}
