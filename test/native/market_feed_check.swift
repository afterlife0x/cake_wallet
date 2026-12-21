import Foundation

private final class PriceProtocol: URLProtocol {
    static let lock = NSLock()
    static var count = 0
    static var failAll = false
    static var failBTC = false
    static let now = 1_800_000_000
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); Self.count += 1; Self.lock.unlock()
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        let base = query.first { $0.name == "base" }!.value!
        let quote = query.first { $0.name == "quote" }!.value!
        precondition(request.url!.host == "prices.cakewallet.com")
        precondition(quote == "fiat.USD" || quote == "fiat.EUR")
        precondition(request.value(forHTTPHeaderField: "x-api-key") == "test-service-key")
        let history = query.contains { $0.name == "start" }
        let status = Self.failAll || (Self.failBTC && base == "crypto.BTC") ? 503 : 200
        let points = history ? ["\(Self.now - 86400)": 100, "\(Self.now - 43200)": 120, "\(Self.now - 900)": 149] : ["\(Self.now)": 150]
        let data = try! JSONSerialization.data(withJSONObject: ["results": points])
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client!.urlProtocol(self, didLoad: data)
        client!.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct MarketFeedChecks {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }
    static func main() async throws {
        let now = Date(timeIntervalSince1970: Double(PriceProtocol.now))
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [PriceProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let access = MarketAccess(fiat: "USD", mode: "enabled", apiKey: "test-service-key")
        let cached = MarketSnapshot(version: 1, fiat: "USD", mode: "enabled", assets: [
            MarketAsset(id: "crypto.BTC", symbol: "BTC", price: 99, updatedAt: now.timeIntervalSince1970 - 3600, failed: false)
        ])
        let loaded = await MarketFeed.load(ids: ["crypto.XMR", "crypto.XMR"], cached: cached, access: access, session: session, now: now)
        let xmr = loaded.assets.first { $0.id == "crypto.XMR" }!
        check(xmr.price == 150 && xmr.change24h == 50, "Real price and 24h baseline must be used")
        check(xmr.updatedAt == now.timeIntervalSince1970 && !xmr.failed, "Use the quote timestamp")
        check((xmr.history?.count ?? 0) >= 3, "The sparkline must contain fetched prices")
        check(PriceProtocol.count == 2, "Duplicate selections must not duplicate network requests")
        _ = await MarketFeed.load(ids: ["crypto.XMR"], cached: loaded, access: access, session: session, now: now)
        check(PriceProtocol.count == 2, "A fresh quote must be shared across widgets")
        _ = await MarketFeed.load(ids: ["crypto.XMR"], cached: loaded, access: access, session: session, force: true, now: now)
        check(PriceProtocol.count == 4, "The refresh button must fetch a fresh quote")
        let beforeRestricted = PriceProtocol.count
        let disabled = await MarketFeed.load(ids: ["crypto.XMR"], cached: loaded,
            access: MarketAccess(fiat: "USD", mode: "disabled", apiKey: ""), session: session, now: now)
        check(disabled.assets.isEmpty && disabled.mode == "disabled", "Disabled prices must clear widget data")
        _ = await MarketFeed.load(ids: ["crypto.XMR"], cached: loaded,
            access: MarketAccess(fiat: "USD", mode: "torOnly", apiKey: ""), session: session, now: now)
        check(PriceProtocol.count == beforeRestricted, "Never bypass disabled or Tor-only settings")
        PriceProtocol.failBTC = true
        let partial = await MarketFeed.load(ids: ["crypto.XMR", "crypto.BTC"], cached: cached, access: access, session: session, now: now)
        let btc = partial.assets.first { $0.id == "crypto.BTC" }!
        check(partial.assets.map(\.id) == ["crypto.XMR", "crypto.BTC"], "Responses retain request order")
        check(btc.price == 99 && btc.failed && btc.updatedAt == cached.assets[0].updatedAt, "Failures retain old values and their age")
        check(partial.assets.first { $0.id == "crypto.XMR" }!.price == 150, "One failed coin must not block the others")
        PriceProtocol.failAll = true
        let eur = await MarketFeed.load(ids: ["crypto.BTC"], cached: cached,
            access: MarketAccess(fiat: "EUR", mode: "enabled", apiKey: "test-service-key"), session: session, now: now)
        check(eur.assets.first?.price == nil, "Never label a cached USD price as EUR")
        let invalid = Data("{\"results\":{\"1799999997\":true,\"1799999998\":0,\"1799999999\":-1,\"1800000000\":\"150.5\",\"1800006000\":900}}".utf8)
        let parsed = try MarketFeed.parse(invalid, now: now)
        check(parsed.count == 1 && parsed[0].1 == 150.5, "Reject booleans, nonpositive prices and future timestamps")
        let beforeInvalid = PriceProtocol.count
        _ = await MarketFeed.load(ids: ["https://invalid", "crypto.XMR/secret"], cached: cached, access: access, session: session, now: now)
        check(PriceProtocol.count == beforeInvalid, "Reject malformed asset IDs before networking")
        print("Market feed checks passed: prices, history, selection, refresh, failures, currency changes, disabled/Tor-only, malformed responses")
    }
}
