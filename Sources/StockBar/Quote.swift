import Foundation

struct Quote: Equatable, Sendable {
    let symbol: String
    let name: String
    let price: Double
    let previousClose: Double
    let decimals: Int
    /// Regular-session closes in order, nulls dropped.
    let points: [Double]
    let session: ClosedRange<Date>

    var change: Double { price - previousClose }
    var changeFraction: Double { previousClose == 0 ? 0 : change / previousClose }
    /// Index symbols like `^GSPC` mean nothing to most people, so indexes go by name.
    var label: String { symbol.hasPrefix("^") ? name : symbol }

    /// Yahoo's chart response has no market-state field; the current regular session is the only signal.
    func isOpen(at date: Date) -> Bool { session.contains(date) }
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
}

extension Quote {
    static func parse(_ data: Data) throws(QuoteError) -> Quote {
        guard let chart = try? JSONDecoder().decode(ChartResponse.self, from: data).chart else {
            throw .unreadable
        }
        if chart.error?.code == "Not Found" { throw .notFound }
        guard let result = chart.result?.first else { throw .unreadable }
        let meta = result.meta
        let period = meta.currentTradingPeriod.regular
        guard period.start <= period.end else { throw .unreadable }
        let closes = result.indicators.quote.first?.close ?? []
        return Quote(
            symbol: meta.symbol,
            name: meta.shortName ?? meta.symbol,
            price: meta.regularMarketPrice,
            previousClose: meta.chartPreviousClose ?? meta.previousClose ?? meta.regularMarketPrice,
            decimals: meta.priceHint ?? 2,
            points: zip(result.timestamp ?? [], closes).compactMap(\.1),
            session: Date(timeIntervalSince1970: period.start)...Date(timeIntervalSince1970: period.end)
        )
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
        let currentTradingPeriod: TradingPeriods
    }
    struct TradingPeriods: Decodable { let regular: Period }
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
              let url = URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(path)?range=1d&interval=5m")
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

    /// `+1.20%` or `−0.25%` with a true minus sign. A change that rounds to zero reads `+0.00%`.
    static func percent(_ fraction: Double) -> String {
        let hundredths = (fraction * 10_000).rounded()
        let digits = String(format: "%.2f", abs(hundredths) / 100)
        return (hundredths < 0 ? "\u{2212}" : "+") + digits + "%"
    }

    /// "S&P 500 7,182.78, down 0.25% today, market closed", for VoiceOver and the tooltip.
    static func summary(_ quote: Quote, open: Bool, stale: Bool) -> String {
        let direction = quote.change < 0 ? "down" : "up"
        let percent = String(format: "%.2f", abs(quote.changeFraction) * 100)
        var text = "\(quote.label) \(price(quote.price, decimals: quote.decimals)), \(direction) \(percent)% today, "
            + (open ? "market open" : "market closed")
        if stale { text += ", not updated in over 5 minutes" }
        return text
    }
}
