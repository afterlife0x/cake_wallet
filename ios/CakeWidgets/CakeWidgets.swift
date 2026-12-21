import SwiftUI
import WidgetKit
import AppIntents

private let accent = Color(red: 97/255, green: 197/255, blue: 255/255)
private let positive = Color(red: 0.38, green: 0.88, blue: 0.72)
private let negative = Color(red: 1, green: 0.43, blue: 0.43)
private let catalogue: [(String, String, String)] = [
    ("crypto.XMR", "XMR", "Monero"), ("crypto.BTC", "BTC", "Bitcoin"),
    ("crypto.ETH", "ETH", "Ethereum"), ("crypto.LTC", "LTC", "Litecoin"),
    ("crypto.SOL", "SOL", "Solana"), ("crypto.ZEC", "ZEC", "Zcash")
]
private func coinName(_ symbol: String) -> String { catalogue.first { $0.1 == symbol }?.2 ?? symbol }
private func emptyCoin(_ id: String) -> MarketAsset {
    let symbol = catalogue.first { $0.0 == id }?.1 ?? String(id.split(separator: ".").last ?? "XMR")
    return MarketAsset(id: id, symbol: symbol, price: nil, updatedAt: nil, failed: true)
}

struct MarketEntry: TimelineEntry {
    let date: Date
    let snapshot: MarketSnapshot
    var assetID: String? = nil
    var assetIDs: [String] = []
    var isPreview = false
    var selected: MarketAsset? {
        guard snapshot.mode != "disabled" else { return nil }
        let id = assetID ?? "crypto.XMR"
        return snapshot.visibleAssets.first { $0.id == id } ?? emptyCoin(id)
    }
    var rows: [MarketAsset] {
        guard snapshot.mode != "disabled" else { return [] }
        let ids = assetIDs.isEmpty ? catalogue.map { $0.0 } : assetIDs
        return ids.map { id in snapshot.visibleAssets.first { $0.id == id } ?? emptyCoin(id) }
    }
    static var preview: MarketEntry {
        let now = Date()
        let values: [(Double, Double)] = [(315.82, 2.14), (86420.12, -0.86), (2842.63, 1.32), (96.24, 0.73), (142.81, -1.42), (42.37, 3.05)]
        let curve: [Double] = [0.35, 0.42, 0.39, 0.61, 0.56, 0.69, 0.52, 0.58, 0.43, 0.50, 0.62, 0.55, 0.72, 0.68, 0.83, 0.76, 0.89, 0.80, 0.92]
        return MarketEntry(date: now, snapshot: MarketSnapshot(version: 1, fiat: "USD", mode: "enabled", assets: catalogue.enumerated().map { index, coin in
            MarketAsset(id: coin.0, symbol: coin.1, price: values[index].0, updatedAt: now.timeIntervalSince1970, failed: false, change24h: values[index].1,
                        history: (values[index].1 < 0 ? Array(curve.reversed()) : curve).map { values[index].0 * (0.96 + $0 * 0.04) })
        }), isPreview: true)
    }
}

private func makeTimeline(snapshot: MarketSnapshot, asset: String? = nil, assets: [String] = []) -> Timeline<MarketEntry> {
    let now = Date()
    return Timeline(entries: [0, 900, 3600, 86400].map {
        MarketEntry(date: now.addingTimeInterval(Double($0)), snapshot: snapshot, assetID: asset, assetIDs: assets)
    }, policy: .after(now.addingTimeInterval(300)))
}
struct MarketProvider: TimelineProvider {
    func placeholder(in context: Context) -> MarketEntry { .preview }
    func getSnapshot(in context: Context, completion: @escaping (MarketEntry) -> Void) {
        completion(context.isPreview ? .preview : MarketEntry(date: Date(), snapshot: MarketCache.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MarketEntry>) -> Void) {
        Task { completion(makeTimeline(snapshot: await MarketFeed.refresh(ids: ["crypto.XMR"]))) }
    }
}

@available(iOS 17.0, *)
struct MarketCoin: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Cryptocurrency")
    static var defaultQuery = MarketCoinQuery()
    var id: String
    var symbol: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(symbol)", subtitle: "\(coinName(symbol))")
    }
}
@available(iOS 17.0, *)
struct MarketCoinQuery: EntityQuery {
    func suggestedEntities() async throws -> [MarketCoin] {
        var coins = catalogue.map { MarketCoin(id: $0.0, symbol: $0.1) }
        for asset in MarketCache.read().visibleAssets where !coins.contains(where: { $0.id == asset.id }) {
            coins.append(MarketCoin(id: asset.id, symbol: asset.symbol))
        }
        return coins
    }
    func entities(for identifiers: [String]) async throws -> [MarketCoin] {
        let coins = try await suggestedEntities()
        return identifiers.compactMap { id in coins.first { $0.id == id } }
    }
    func defaultResult() async -> MarketCoin? { MarketCoin(id: "crypto.XMR", symbol: "XMR") }
}
@available(iOS 17.0, *)
struct MarketIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Crypto price"
    static var description = IntentDescription("Choose a cryptocurrency. Prices use the currency selected in Cake Wallet.")
    @Parameter(title: "Cryptocurrency") var asset: MarketCoin?
}
@available(iOS 17.0, *)
struct WatchlistIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Crypto watchlist"
    static var description = IntentDescription("Choose up to six coins in the order you want to see them.")
    @Parameter(title: "First coin") var first: MarketCoin?
    @Parameter(title: "Second coin") var second: MarketCoin?
    @Parameter(title: "Third coin") var third: MarketCoin?
    @Parameter(title: "Fourth coin (large widget)") var fourth: MarketCoin?
    @Parameter(title: "Fifth coin (large widget)") var fifth: MarketCoin?
    @Parameter(title: "Sixth coin (large widget)") var sixth: MarketCoin?
    init() {
        first = MarketCoin(id: "crypto.XMR", symbol: "XMR")
        second = MarketCoin(id: "crypto.BTC", symbol: "BTC")
        third = MarketCoin(id: "crypto.ETH", symbol: "ETH")
        fourth = MarketCoin(id: "crypto.LTC", symbol: "LTC")
        fifth = MarketCoin(id: "crypto.SOL", symbol: "SOL")
        sixth = MarketCoin(id: "crypto.ZEC", symbol: "ZEC")
    }
    var ids: [String] {
        let ids = [first?.id ?? "crypto.XMR", second?.id ?? "crypto.BTC", third?.id ?? "crypto.ETH",
                   fourth?.id ?? "crypto.LTC", fifth?.id ?? "crypto.SOL", sixth?.id ?? "crypto.ZEC"]
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
@available(iOS 17.0, *)
struct RefreshMarketIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh prices"
    static var openAppWhenRun = false
    @Parameter(title: "Assets") var ids: [String]
    init() { ids = [] }
    init(ids: [String]) { self.ids = ids }
    func perform() async throws -> some IntentResult {
        _ = await MarketFeed.refresh(ids: ids, force: true)
        WidgetCenter.shared.reloadTimelines(ofKind: "CakePrice")
        WidgetCenter.shared.reloadTimelines(ofKind: "CakeAssetPrice")
        WidgetCenter.shared.reloadTimelines(ofKind: "CakeWatchlist")
        return .result()
    }
}
@available(iOS 17.0, *)
struct ConfigurableProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MarketEntry { .preview }
    func snapshot(for configuration: MarketIntent, in context: Context) async -> MarketEntry {
        context.isPreview ? .preview : MarketEntry(date: Date(), snapshot: MarketCache.read(), assetID: configuration.asset?.id)
    }
    func timeline(for configuration: MarketIntent, in context: Context) async -> Timeline<MarketEntry> {
        let id = configuration.asset?.id ?? "crypto.XMR"
        return makeTimeline(snapshot: await MarketFeed.refresh(ids: [id]), asset: id)
    }
}
@available(iOS 17.0, *)
struct WatchlistProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MarketEntry { .preview }
    func snapshot(for configuration: WatchlistIntent, in context: Context) async -> MarketEntry {
        context.isPreview ? .preview : MarketEntry(date: Date(), snapshot: MarketCache.read(), assetIDs: Array(configuration.ids.prefix(context.family == .systemLarge ? 6 : 3)))
    }
    func timeline(for configuration: WatchlistIntent, in context: Context) async -> Timeline<MarketEntry> {
        let ids = Array(configuration.ids.prefix(context.family == .systemLarge ? 6 : 3))
        return makeTimeline(snapshot: await MarketFeed.refresh(ids: ids), assets: ids)
    }
}

private struct CoinBadge: View {
    let symbol: String
    var size: CGFloat = 30
    private var color: Color {
        switch symbol {
        case "XMR": return Color(red: 0.996, green: 0.392, blue: 0.071)
        case "BTC": return Color(red: 0.969, green: 0.576, blue: 0.102)
        case "ETH": return .white
        case "LTC": return Color(red: 0.11, green: 0.38, blue: 0.79)
        case "SOL": return Color(red: 0.06, green: 0.06, blue: 0.06)
        case "ZEC": return Color(red: 0.894, green: 0.647, blue: 0.043)
        default: return accent
        }
    }
    private var mark: String {
        switch symbol { case "BTC": return "₿"; case "XMR": return "ɱ"; case "ETH": return "♦"; case "LTC": return "Ł"; case "ZEC": return "ⓩ"; case "SOL": return "≋"; default: return String(symbol.prefix(1)) }
    }
    var body: some View {
        Group {
            if catalogue.contains(where: { $0.1 == symbol }) {
                Image("Crypto_\(symbol)").renderingMode(.original).resizable().scaledToFit()
                    .padding(size * 0.04)
                    .frame(width: size, height: size).background(color, in: Circle())
            } else {
                Text(mark).font(.system(size: size * 0.64, weight: .bold, design: .rounded))
                    .foregroundStyle(.white).frame(width: size, height: size).background(color, in: Circle())
            }
        }.accessibilityLabel(coinName(symbol))
    }
}
private struct Sparkline: View {
    let values: [Double]
    let color: Color
    var body: some View {
        GeometryReader { proxy in
            let points = values.filter { $0.isFinite && $0 > 0 }
            let low = points.min() ?? 0, high = points.max() ?? 1
            let span = max(high - low, max(abs(high) * 0.0001, 0.000001))
            let path = Path { path in
                for (i, value) in points.enumerated() {
                    let point = CGPoint(x: proxy.size.width * CGFloat(i) / CGFloat(max(points.count - 1, 1)),
                                        y: 2 + (proxy.size.height - 4) * CGFloat(1 - (value - low) / span))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
            }
            path.stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }.accessibilityLabel("24 hour price history")
    }
}

/// Cake's translucent colors stay at the edges to preserve price contrast.
private struct CakePassBackground: View {
    private let yellow = Color(red: 1, green: 0.78, blue: 0.06)
    private let blue = Color(red: 0.16, green: 0.69, blue: 0.98)
    private let orange = Color(red: 1, green: 0.35, blue: 0.05)

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.19, green: 0.12, blue: 0.24),
                             Color(red: 0.085, green: 0.065, blue: 0.125)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(
                    colors: [yellow.opacity(0.32), yellow.opacity(0.035), .clear],
                    center: UnitPoint(x: 1.02, y: 0.05), startRadius: 0, endRadius: width * 0.70)
                RadialGradient(
                    colors: [blue.opacity(0.36), blue.opacity(0.035), .clear],
                    center: UnitPoint(x: 1.02, y: 0.53), startRadius: 0, endRadius: width * 0.62)
                RadialGradient(
                    colors: [orange.opacity(0.32), orange.opacity(0.035), .clear],
                    center: UnitPoint(x: 0.92, y: 1.10), startRadius: 0, endRadius: width * 0.65)
                RoundedRectangle(cornerRadius: 23).strokeBorder(
                    LinearGradient(colors: [yellow.opacity(0.35), blue.opacity(0.46), orange.opacity(0.40)],
                                   startPoint: .topTrailing, endPoint: .bottomLeading), lineWidth: 1.2)
                RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.04), lineWidth: 5)
                RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
            }
        }.accessibilityHidden(true)
    }
}

struct MarketView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MarketEntry
    var watchlist = false
    private var accessory: Bool {
        if #available(iOS 16.0, *) { return family == .accessoryInline || family == .accessoryRectangular }
        return false
    }
    private var wide: Bool { family == .systemMedium || family == .systemLarge }
    private func price(_ asset: MarketAsset) -> String {
        guard let price = asset.price else { return "—" }
        let formatter = NumberFormatter(); formatter.numberStyle = .currency
        formatter.currencyCode = entry.snapshot.fiat
        if entry.snapshot.fiat == "USD" { formatter.currencySymbol = "$" }
        formatter.maximumFractionDigits = price < 1 ? 6 : 2
        return formatter.string(from: NSNumber(value: price)) ?? "—"
    }
    private func tint(_ asset: MarketAsset) -> Color { (asset.change24h ?? 0) >= 0 ? positive : negative }
    private func link(_ asset: MarketAsset?) -> URL {
        var parts = URLComponents(string: "cakewallet://market")!
        parts.queryItems = [URLQueryItem(name: "asset", value: asset?.id)]; return parts.url!
    }
    private var background: some View { CakePassBackground() }
    private var header: some View {
        HStack(spacing: 8) {
            Text(watchlist ? "Favorites" : "Market price").font(.system(size: 11, weight: .medium))
            Spacer(minLength: 0)
            if #available(iOS 17.0, *) {
                Button(intent: RefreshMarketIntent(ids: watchlist ? entry.rows.map(\.id) : [entry.selected?.id ?? "crypto.XMR"])) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium))
                }.buttonStyle(.plain).accessibilityLabel("Refresh prices")
            }
        }.foregroundStyle(.white.opacity(0.65)).unredacted()
    }
    @ViewBuilder private func change(_ asset: MarketAsset) -> some View {
        if let change = asset.change24h, change.isFinite, !asset.stale(at: entry.date) {
            Text(String(format: "%@%.2f%%", change >= 0 ? "+" : "", change))
                .font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(tint(asset))
        } else if asset.price == nil {
            Text(MarketAccess.read() == nil ? "Open Cake once to connect" : "Price unavailable").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
        } else { Text("24h unavailable").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)) }
    }
    @ViewBuilder private func status(_ asset: MarketAsset) -> some View {
        if let time = asset.updatedAt {
            HStack(spacing: 3) {
                Text(asset.stale(at: entry.date) ? "Last update" : "Updated")
                Text(Date(timeIntervalSince1970: time), style: .time)
            }.font(.system(size: 9)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    @ViewBuilder private func chart(_ asset: MarketAsset) -> some View {
        if let history = asset.history, history.count >= 2 {
            Sparkline(values: history, color: asset.stale(at: entry.date) ? .gray : tint(asset))
        } else {
            VStack(spacing: 4) {
                Image(systemName: "chart.xyaxis.line").font(.system(size: 18))
                Text("History updates in Cake").font(.system(size: 9))
            }.foregroundStyle(.white.opacity(0.35)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func row(_ asset: MarketAsset) -> some View {
        Link(destination: link(asset)) {
            HStack(spacing: 9) {
                CoinBadge(symbol: asset.symbol, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(asset.symbol).font(.system(size: 13, weight: .semibold))
                    Text(coinName(asset.symbol)).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                }.frame(width: 50, alignment: .leading)
                chart(asset).frame(maxWidth: .infinity).frame(height: 27)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(price(asset)).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    change(asset)
                }.frame(minWidth: 75, alignment: .trailing)
            }.foregroundStyle(.white)
        }
    }
    @ViewBuilder private var content: some View {
        if accessory {
            if let asset = entry.selected {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(asset.symbol)  \(price(asset))").font(.headline).minimumScaleFactor(0.65).lineLimit(1)
                    change(asset)
                }
            } else { Text("Prices disabled in Cake").font(.caption) }
        } else {
            VStack(alignment: .leading, spacing: family == .systemSmall || (watchlist && family == .systemMedium) ? 6 : 10) {
                header
                if entry.snapshot.mode == "disabled" {
                    Spacer(); Label("Prices disabled in Cake", systemImage: "eye.slash").font(.caption); Spacer()
                } else if watchlist {
                    let assets = Array(entry.rows.prefix(family == .systemLarge ? 6 : 3))
                    VStack(spacing: family == .systemLarge ? 12 : 2) {
                        ForEach(assets) { asset in row(asset) }
                    }.frame(maxHeight: .infinity, alignment: .top)
                    if let oldest = assets.min(by: { ($0.updatedAt ?? 0) < ($1.updatedAt ?? 0) }) { status(oldest) }
                } else if let asset = entry.selected {
                    if wide {
                        HStack(alignment: .top) {
                            CoinBadge(symbol: asset.symbol, size: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(coinName(asset.symbol)).font(.system(size: 15, weight: .semibold))
                                Text(asset.symbol).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(price(asset)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                                change(asset)
                            }
                        }
                        HStack(alignment: .bottom, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("24 HOURS").font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
                                status(asset)
                            }
                            chart(asset).frame(height: 42)
                        }
                    } else {
                        HStack(spacing: 8) {
                            CoinBadge(symbol: asset.symbol, size: 29)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(coinName(asset.symbol)).font(.system(size: 12, weight: .semibold))
                                Text(asset.symbol).font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                            }
                        }
                        Spacer(minLength: 0)
                        Text(price(asset)).font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .foregroundStyle(asset.change24h != nil && !asset.stale(at: entry.date) ? tint(asset) : .white)
                        HStack { change(asset); Spacer(minLength: 0); Text("24h").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4)) }
                        status(asset)
                    }
                }
            }.padding(wide ? 15 : 13).foregroundStyle(.white)
        }
    }
    @ViewBuilder private var presentation: some View {
        if entry.isPreview { content.unredacted() } else { content }
    }
    var body: some View {
        Group {
            if #available(iOS 17.0, *) {
                presentation.containerBackground(for: .widget) { if !accessory { background } }
            } else { presentation.background(accessory ? AnyView(Color.clear) : AnyView(background)) }
        }.widgetURL(link(entry.selected))
    }
}
private var priceFamilies: [WidgetFamily] {
    if #available(iOS 16.0, *) { return [.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular] }
    return [.systemSmall, .systemMedium]
}
@available(iOS 17.0, *)
struct CakePriceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CakeAssetPrice", intent: MarketIntent.self, provider: ConfigurableProvider()) { MarketView(entry: $0) }
            .configurationDisplayName("Crypto price").description("Monero, Bitcoin and more. Choose your coin to see its price and 24-hour trend.")
            .supportedFamilies(priceFamilies).contentMarginsDisabled()
    }
}
@available(iOS 17.0, *)
struct MigratedCakePriceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CakePrice", intent: MarketIntent.self, provider: ConfigurableProvider()) { MarketView(entry: $0) }
            .configurationDisplayName("Monero & crypto").description("Choose any coin. Prices update independently of the app.")
            .supportedFamilies(priceFamilies).contentMarginsDisabled()
    }
}
struct LegacyCakePriceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CakePrice", provider: MarketProvider()) { MarketView(entry: $0) }
            .configurationDisplayName("Monero price").description("Monero prices from Cake Wallet.")
            .supportedFamilies(priceFamilies)
    }
}
@available(iOS 17.0, *)
struct CakeWatchlistWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "CakeWatchlist", intent: WatchlistIntent.self, provider: WatchlistProvider()) { MarketView(entry: $0, watchlist: true) }
            .configurationDisplayName("Crypto watchlist").description("Choose your coins. Compare prices, 24-hour changes and price charts.")
            .supportedFamilies([.systemMedium, .systemLarge]).contentMarginsDisabled()
    }
}
struct LegacyCakeWatchlistWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "CakeWatchlist", provider: MarketProvider()) { MarketView(entry: $0, watchlist: true) }
            .configurationDisplayName("Crypto watchlist").description("Monero, Bitcoin and Ethereum prices from Cake Wallet.")
            .supportedFamilies([.systemMedium, .systemLarge])
    }
}
@available(iOS 17.0, *)
@main struct CakeWidgetBundle: WidgetBundle {
    var body: some Widget {
        CakePriceWidget()
        CakeWatchlistWidget()
        MigratedCakePriceWidget()
    }
}
#if DEBUG
struct CakeMarketPreviews: PreviewProvider {
    static var previews: some View {
        MarketView(entry: .preview).previewContext(WidgetPreviewContext(family: .systemSmall))
        MarketView(entry: .preview).previewContext(WidgetPreviewContext(family: .systemMedium))
        MarketView(entry: .preview, watchlist: true).previewContext(WidgetPreviewContext(family: .systemMedium))
        MarketView(entry: .preview, watchlist: true).previewContext(WidgetPreviewContext(family: .systemLarge))
    }
}
#endif
