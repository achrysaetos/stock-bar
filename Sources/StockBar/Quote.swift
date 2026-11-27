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
    /// The closes of the day the data is from, in order, nulls dropped.
    let points: [Point]
    /// The trading hours of the day `points` is from. The line spans them.
    let day: TradingHours
    /// The trading hours Yahoo reports for now. Overnight they move to the next trading day while
    /// `points` still holds the last one, so only market state uses them.
    let current: TradingHours
    var fiftyTwoWeekHigh: Double?

    struct Point: Equatable, Sendable {
        let time: Date
        let price: Double
        let session: Session
    }

    var change: Double { price - previousClose }
    var changeFraction: Double { previousClose == 0 ? 0 : change / previousClose }
    /// Index symbols like `^GSPC` mean nothing to most people, so indexes go by name.
    var label: String { symbol.hasPrefix("^") ? name : symbol }

    /// The latest trade when the newest point is from pre-market or after hours, with its move from the
    /// last regular close. It stays until the next day's data replaces it.
    var extendedTrade: ExtendedTrade? {
        guard price != 0, let last = points.last, last.session != .regular else { return nil }
        return ExtendedTrade(session: last.session, price: last.price, fraction: last.price / price - 1)
    }

    struct ExtendedTrade: Equatable {
        let session: Session
        let price: Double
        let fraction: Double
    }

    /// What the menu bar and a watchlist row lead with: the latest extended-hours trade when there is
    /// one, otherwise the regular price and the day's change.
    var headline: (price: Double, fraction: Double, isExtended: Bool) {
        if let trade = extendedTrade { return (trade.price, trade.fraction, true) }
        return (price, changeFraction, false)
    }

    /// Each stretch of the line takes the direction of the number it belongs to: the latest extended
    /// session's stretch follows that trade's move from the close, as the headline does, and the rest
    /// follows the day's change.
    func lineRises(in session: Session) -> Bool {
        if let trade = extendedTrade, trade.session == session { return !Format.isDown(trade.fraction) }
        return !Format.isDown(changeFraction)
    }

    func phase(at date: Date) -> MarketPhase { current.phase(at: date) }
    func isTrading(at date: Date) -> Bool { phase(at: date) != .closed }
}

/// Which part of the trading day a point is from.
enum Session: Equatable, Sendable {
    case preMarket, regular, afterHours

    var title: String {
        switch self {
        case .preMarket: "Pre-market"
        case .regular: "Regular session"
        case .afterHours: "After hours"
        }
    }
}

/// One trading day's hours. Yahoo's chart response has no market-state field; these are the only signal.
struct TradingHours: Equatable, Sendable {
    let regular: ClosedRange<Date>
    /// Pre-market open to after-hours close; nil for symbols without extended hours, such as indexes.
    var extended: ClosedRange<Date>?

    var span: ClosedRange<Date> { extended ?? regular }

    /// Half-open like `session(of:)`: the closing bell ends the session.
    func phase(at date: Date) -> MarketPhase {
        if regular.lowerBound <= date, date < regularEnd { return .open }
        guard let extended, extended.lowerBound <= date, date < extended.upperBound else { return .closed }
        return date < regular.lowerBound ? .preMarket : .afterHours
    }

    /// Crypto and currencies report a day that stops a minute short of the next one. Only that minute is
    /// bridged, so a day Yahoo has stopped rolling forward, like a future's over a weekend, reads closed.
    private var regularEnd: Date {
        let length = regular.upperBound.timeIntervalSince(regular.lowerBound)
        return length >= 23.5 * 3600 ? regular.lowerBound.addingTimeInterval(24 * 3600) : regular.upperBound
    }

    /// Bars are stamped at the start of their interval, so the bar stamped at the closing bell is the
    /// first after-hours bar.
    func session(of time: Date) -> Session {
        guard extended != nil else { return .regular }
        if time < regular.lowerBound { return .preMarket }
        return time < regular.upperBound ? .regular : .afterHours
    }

    /// The earliest trading start after `date`, if these hours have one.
    func nextOpen(after date: Date) -> Date? {
        [extended?.lowerBound, regular.lowerBound].compactMap { $0 }.filter { $0 > date }.min()
    }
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

    /// Worth retrying soon: the network or Yahoo's servers may be back in a minute. A missing symbol
    /// or unreadable data won't be.
    var isTransient: Bool {
        switch self {
        case .unreachable: true
        case .http(let status): (500...599).contains(status)
        case .notFound, .rateLimited, .unreadable: false
        }
    }

    /// The error for an HTTP status, or nil for 200.
    init?(status: Int) {
        switch status {
        case 200: return nil
        case 404: self = .notFound
        case 429: self = .rateLimited
        default: self = .http(status)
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
        guard let result = try? JSONDecoder().decode(ChartResponse.self, from: data).chart.result?.first else {
            throw .unreadable
        }
        let meta = result.meta
        let hasExtendedHours = meta.hasPrePostMarketData == true
        guard let current = TradingHours(meta.currentTradingPeriod, extendedHours: hasExtendedHours) else {
            throw .unreadable
        }
        let closes = result.indicators.quote.first?.close ?? []
        let timed = zip(result.timestamp ?? [], closes).compactMap { time, close in
            close.map { (time: Date(timeIntervalSince1970: time), price: $0) }
        }
        let day = meta.tradingPeriods.flatMap { TradingHours($0, extendedHours: hasExtendedHours) }
            ?? TradingHours(covering: timed.map(\.time), current: current)
        let points = timed.map { Point(time: $0.time, price: $0.price, session: day.session(of: $0.time)) }
        return Quote(
            symbol: meta.symbol,
            name: meta.shortName ?? meta.symbol,
            price: meta.regularMarketPrice,
            previousClose: meta.chartPreviousClose ?? meta.previousClose ?? meta.regularMarketPrice,
            decimals: meta.priceHint ?? 2,
            points: points,
            day: day,
            current: current,
            fiftyTwoWeekHigh: meta.fiftyTwoWeekHigh
        )
    }
}

private extension TradingHours {
    /// For a response without the points' own hours. `current` fits while the points lie inside it;
    /// once Yahoo moves it to the next day it would misplace them all, so their own span is used,
    /// untagged.
    init(covering times: [Date], current: TradingHours) {
        if let first = times.first, let last = times.last, !times.allSatisfy(current.span.contains) {
            self.init(regular: first...last)
        } else {
            self = current
        }
    }

    init?(_ periods: ChartResponse.Periods, extendedHours: Bool) {
        guard let regular = periods.regular?.range else { return nil }
        self.regular = regular
        if extendedHours, let pre = periods.pre, let post = periods.post, pre.start <= post.end {
            extended = Date(timeIntervalSince1970: pre.start)...Date(timeIntervalSince1970: post.end)
        }
    }
}

private struct ChartResponse: Decodable {
    struct Chart: Decodable { let result: [Result]? }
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
        /// Now: today's hours, or the next trading day's overnight.
        let currentTradingPeriod: Periods
        /// The hours of the day the points are from.
        let tradingPeriods: Periods?
    }
    /// `currentTradingPeriod` holds one period per session. `tradingPeriods` holds nested lists, keyed
    /// by session for symbols with extended hours and a bare list of regular periods for the rest.
    struct Periods: Decodable {
        var pre: Period?
        var regular: Period?
        var post: Period?

        private enum Keys: String, CodingKey { case pre, regular, post }

        init(from decoder: Decoder) throws {
            if let keyed = try? decoder.container(keyedBy: Keys.self) {
                func period(_ key: Keys) -> Period? {
                    (try? keyed.decode(Period.self, forKey: key))
                        ?? (try? keyed.decode([[Period]].self, forKey: key))?.first?.first
                }
                (pre, regular, post) = (period(.pre), period(.regular), period(.post))
            } else {
                regular = (try? decoder.singleValueContainer().decode([[Period]].self))?.first?.first
            }
        }
    }
    struct Period: Decodable {
        let start: Double
        let end: Double

        var range: ClosedRange<Date>? {
            start <= end ? Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: end) : nil
        }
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
        var request = URLRequest(url: url)
        // Yahoo answers some non-browser user agents, such as curl's, with 429.
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw .unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw .unreachable }
        if let error = QuoteError(status: status) { throw error }
        return try Quote.parse(data)
    }

    /// No cache: Yahoo allows 30 seconds of caching, which would let Refresh return an old quote as
    /// fresh. The resource timeout caps a response that trickles in, which the per-request timeout,
    /// reset by each byte, doesn't.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()
}

enum Format {
    static func price(_ value: Double, decimals: Int, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)).grouping(.automatic).locale(locale))
    }

    /// `8.4% below high`, or `At high` once the price reaches it.
    static func belowHigh(price: Double, high: Double) -> String? {
        guard high > 0 else { return nil }
        let below = (1 - price / high) * 100
        guard below >= 0.05 else { return "At high" }
        return String(format: "%.1f%% below high", below)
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

    /// A watchlist row's caption: the error, the last update once the numbers are out of date, or the
    /// distance below the 52-week high from the price the row shows (the latest trade outside regular
    /// hours).
    static func caption(_ entry: Entry, stale: Bool, now: Date = .now) -> String? {
        if let error = entry.error { return error.caption }
        if stale, let fetchedAt = entry.fetchedAt { return updated(fetchedAt, now: now) }
        guard let quote = entry.quote, let high = quote.fiftyTwoWeekHigh else { return nil }
        return belowHigh(price: quote.headline.price, high: high)
    }

    /// "Updated 3:45 PM" today, or "Updated Nov 21" for an earlier day, so data from before a weekend
    /// offline doesn't read as today's.
    static func updated(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let when = calendar.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
        return "Updated \(when)"
    }

    /// A Google search for the symbol's stock card, such as "NVDA stock" or "S&P 500 stock".
    static func searchURL(for label: String) -> URL {
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [URLQueryItem(name: "q", value: "\(label) stock")]
        return components.url!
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
        var parts: [String]
        if let trade = quote.extendedTrade {
            parts = ["\(quote.label) \(price(trade.price, decimals: quote.decimals)) \(trade.session.title.lowercased())",
                     "\(move(trade.fraction)) from the \(close) close"]
            if trade.session == .afterHours { parts.append(day) }
        } else {
            parts = ["\(quote.label) \(close)", day]
        }
        // The trade already names its session; repeating it as the market state reads twice.
        if phase.title != quote.extendedTrade?.session.title { parts.append(phase.title.lowercased()) }
        var text = parts.joined(separator: ", ")
        if stale { text += ", out of date" }
        return text
    }
}
