import Foundation

struct Quote: Equatable, Sendable {
    let symbol: String
    let name: String
    /// The regular session's latest price, or its close once the session ends. Pre-market and
    /// after-hours trades stay out of it, as on quote sites, so a move outside regular hours counts
    /// toward the next session instead of twice.
    let price: Double
    let previousClose: Double
    let decimals: Int
    /// The day's closes in order, nulls dropped: `preCount` pre-market points, then the regular
    /// session, then `postCount` after-hours points.
    let points: [Point]
    var preCount = 0
    var postCount = 0
    let session: ClosedRange<Date>
    /// Pre-market open to after-hours close; nil for symbols without extended hours, such as indexes.
    var extendedHours: ClosedRange<Date>?
    var fiftyTwoWeekHigh: Double?

    struct Point: Equatable, Sendable {
        let time: Date
        let price: Double
    }

    var change: Double { price - previousClose }
    var changeFraction: Double { previousClose == 0 ? 0 : change / previousClose }
    /// Index symbols like `^GSPC` mean nothing to most people, so indexes go by name.
    var label: String { symbol.hasPrefix("^") ? name : symbol }

    /// The latest pre-market or after-hours trade, with its move against the last regular close. Nil
    /// when the newest point is from the regular session. It stays set overnight, until the next day's
    /// data replaces it.
    var extendedTrade: ExtendedTrade? {
        guard price != 0, let last = points.last?.price else { return nil }
        if postCount > 0 { return ExtendedTrade(phase: .afterHours, price: last, fraction: last / price - 1) }
        if preCount > 0, preCount == points.count {
            return ExtendedTrade(phase: .preMarket, price: last, fraction: last / price - 1)
        }
        return nil
    }

    struct ExtendedTrade: Equatable {
        /// `.preMarket` or `.afterHours`.
        let phase: MarketPhase
        let price: Double
        let fraction: Double
    }

    /// Each stretch of the line takes the direction of the number it belongs to: the latest extended
    /// session's stretch follows that trade's move from the close, as the menu bar's percent does, and
    /// the rest follows the day's change.
    func lineRises(in phase: MarketPhase) -> Bool {
        if let trade = extendedTrade, trade.phase == phase { return !Format.isDown(trade.fraction) }
        return !Format.isDown(changeFraction)
    }

    /// The span the line covers: the whole trading day, extended hours included, so a point's position
    /// shows its time of day.
    var window: ClosedRange<Date> { extendedHours ?? session }

    /// Yahoo's chart response has no market-state field; the trading periods are the only signal.
    func phase(at date: Date) -> MarketPhase {
        if session.contains(date) { return .open }
        guard let extendedHours, extendedHours.contains(date) else { return .closed }
        return date < session.lowerBound ? .preMarket : .afterHours
    }

    func isTrading(at date: Date) -> Bool { phase(at: date) != .closed }
}

enum MarketPhase: Equatable, Sendable {
    case preMarket, open, afterHours, closed

    var title: String {
        switch self {
        case .preMarket: "Pre-market"
        case .open: "Market open"
        case .afterHours: "After hours"
        case .closed: "Market closed"
        }
    }
}

enum QuoteError: Error, Equatable, Sendable {
    case notFound, rateLimited, unreachable, unreadable, http(Int)

    var message: String {
        switch self {
        case .notFound: "Yahoo Finance has no symbol by that name."
        case .rateLimited: "Yahoo Finance is rate-limiting requests. Retrying in 5 minutes."
        case .unreachable: "Couldn't reach Yahoo Finance."
        case .unreadable: "Yahoo Finance returned data Stock Bar couldn't read."
        case .http(let status): "Yahoo Finance returned HTTP \(status)."
        }
    }

    /// Short enough for a watchlist row's caption. The row's tooltip shows the full message.
    var caption: String {
        switch self {
        case .notFound: "Symbol not found"
        case .rateLimited: "Rate limited"
        case .unreachable: "Can't reach Yahoo"
        case .unreadable: "Unreadable data"
        case .http(let status): "HTTP \(status)"
        }
    }
}

extension Quote {
    static func parse(_ data: Data) throws(QuoteError) -> Quote {
        guard let chart = try? JSONDecoder().decode(ChartResponse.self, from: data).chart else {
            throw .unreadable
        }
        if chart.error?.code == "Not Found" { throw .notFound }
        guard let result = chart.result?.first else { throw .unreadable }
        let meta = result.meta
        let periods = meta.currentTradingPeriod
        let regular = periods.regular
        guard regular.start <= regular.end else { throw .unreadable }
        let closes = result.indicators.quote.first?.close ?? []
        let timed = zip(result.timestamp ?? [], closes).compactMap { time, close in
            close.map { Point(time: Date(timeIntervalSince1970: time), price: $0) }
        }
        var quote = Quote(
            symbol: meta.symbol,
            name: meta.shortName ?? meta.symbol,
            price: meta.regularMarketPrice,
            previousClose: meta.chartPreviousClose ?? meta.previousClose ?? meta.regularMarketPrice,
            decimals: meta.priceHint ?? 2,
            points: timed,
            session: Date(timeIntervalSince1970: regular.start)...Date(timeIntervalSince1970: regular.end)
        )
        quote.fiftyTwoWeekHigh = meta.fiftyTwoWeekHigh
        if meta.hasPrePostMarketData == true, let pre = periods.pre, let post = periods.post, pre.start <= post.end {
            // The bar stamped at the closing bell belongs to the regular session.
            quote.preCount = timed.count { $0.time < quote.session.lowerBound }
            quote.postCount = timed.count { $0.time > quote.session.upperBound }
            quote.extendedHours = Date(timeIntervalSince1970: pre.start)...Date(timeIntervalSince1970: post.end)
        }
        return quote
    }
}

private struct ChartResponse: Decodable {
    struct Chart: Decodable {
        let result: [Result]?
        let error: Failure?
    }
    struct Failure: Decodable { let code: String }
    struct Result: Decodable {
        let meta: Meta
        let timestamp: [Double]?
        let indicators: Indicators
    }
    struct Meta: Decodable {
        let symbol: String
        let shortName: String?
        let regularMarketPrice: Double
        let chartPreviousClose: Double?
        let previousClose: Double?
        let priceHint: Int?
        let fiftyTwoWeekHigh: Double?
        let hasPrePostMarketData: Bool?
        let currentTradingPeriod: TradingPeriods
    }
    struct TradingPeriods: Decodable {
        let pre: Period?
        let regular: Period
        let post: Period?
    }
    struct Period: Decodable {
        let start: Double
        let end: Double
    }
    struct Indicators: Decodable { let quote: [Series] }
    struct Series: Decodable { let close: [Double?]? }

    let chart: Chart
}

enum Yahoo {
    static func fetch(_ symbol: String) async throws(QuoteError) -> Quote {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        guard let path = symbol.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(path)?range=1d&interval=5m&includePrePost=true")
        else { throw .notFound }
        var request = URLRequest(url: url, timeoutInterval: 20)
        // Yahoo answers some non-browser user agents, such as curl's, with 429.
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw .unreachable
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try Quote.parse(data)
        case 404: throw .notFound
        case 429: throw .rateLimited
        case let status: throw .http(status ?? 0)
        }
    }
}

enum Format {
    static func price(_ value: Double, decimals: Int, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).grouping(.automatic).locale(locale))
    }

    /// `8.4% below 52w high`, or `At 52w high` once the price reaches it.
    static func belowHigh(price: Double, high: Double) -> String? {
        guard high > 0 else { return nil }
        let below = (1 - price / high) * 100
        guard below >= 0.05 else { return "At 52w high" }
        return String(format: "%.1f%% below 52w high", below)
    }

    /// `+1.20%` or `−0.25%` with a true minus sign. A change that rounds to zero reads `+0.00%`.
    static func percent(_ fraction: Double) -> String {
        let hundredths = (fraction * 10_000).rounded()
        let digits = String(format: "%.2f", abs(hundredths) / 100)
        return (isDown(fraction) ? "\u{2212}" : "+") + digits + "%"
    }

    /// Whether `percent` shows the change as a loss. Colors follow this, not the unrounded value, so a
    /// change shown as `+0.00%` is never drawn red.
    static func isDown(_ fraction: Double) -> Bool {
        (fraction * 10_000).rounded() < 0
    }

    /// Stands in for a number too old to trust.
    static let placeholder = "\u{2014}"

    /// "S&P 500 7,182.78, down 0.25% today, market closed", or outside regular hours "NVDA 151.22
    /// after hours, up 1.29% from the 149.30 close, down 3.91% today, market closed", for VoiceOver
    /// and the tooltip.
    static func summary(_ quote: Quote, phase: MarketPhase, stale: Bool) -> String {
        func move(_ fraction: Double) -> String {
            (isDown(fraction) ? "down " : "up ") + String(format: "%.2f", abs(fraction) * 100) + "%"
        }
        let day = move(quote.changeFraction) + " today"
        let close = price(quote.price, decimals: quote.decimals)
        var text = "\(quote.label) "
        if let trade = quote.extendedTrade {
            text += "\(price(trade.price, decimals: quote.decimals)) \(trade.phase.title.lowercased()), "
                + "\(move(trade.fraction)) from the \(close) close, "
            if trade.phase == .afterHours { text += day + ", " }
        } else {
            text += "\(close), \(day), "
        }
        text += phase.title.lowercased()
        if stale { text += ", out of date" }
        return text
    }
}
