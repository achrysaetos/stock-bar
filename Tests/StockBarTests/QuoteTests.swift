import Foundation
import Testing
@testable import StockBar

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func parseFixture(_ name: String) throws -> Quote {
    try Quote.parse(fixture(name))
}

/// The fixture as Yahoo returns it overnight, with `currentTradingPeriod` moved to the next day.
func fixture(_ name: String, shiftingCurrentPeriodBy seconds: Double, droppingDayHours: Bool = false) throws -> Data {
    var json = try #require(try JSONSerialization.jsonObject(with: fixture(name)) as? [String: Any])
    var chart = try #require(json["chart"] as? [String: Any])
    var result = try #require((chart["result"] as? [[String: Any]])?.first)
    var meta = try #require(result["meta"] as? [String: Any])
    var periods = try #require(meta["currentTradingPeriod"] as? [String: [String: Any]])
    for (key, period) in periods {
        var shifted = period
        for bound in ["start", "end"] { shifted[bound] = (period[bound] as? Double ?? 0) + seconds }
        periods[key] = shifted
    }
    meta["currentTradingPeriod"] = periods
    if droppingDayHours { meta["tradingPeriods"] = nil }
    result["meta"] = meta
    chart["result"] = [result]
    json["chart"] = chart
    return try JSONSerialization.data(withJSONObject: json)
}

func date(_ unix: TimeInterval) -> Date { Date(timeIntervalSince1970: unix) }

@Suite struct ParsingTests {
    @Test func indexUsesItsNameAsLabel() throws {
        let quote = try parseFixture("gspc-1d")
        #expect(quote.symbol == "^GSPC")
        #expect(quote.name == "S&P 500")
        #expect(quote.label == "S&P 500")
        #expect(quote.price == 7182.78)
        #expect(quote.previousClose == 7201.09)
        #expect(quote.decimals == 2)
        #expect(quote.points.count == 79)
        #expect(quote.day.regular == date(1_795_617_000)...date(1_795_640_400))
        #expect(quote.day.extended == nil)
        #expect(quote.extendedTrade == nil)
        #expect(quote.change < 0)
        #expect(abs(quote.changeFraction - (7182.78 - 7201.09) / 7201.09) < 1e-12)
    }

    @Test func stockUsesItsSymbolAsLabel() throws {
        let quote = try parseFixture("nvda-1d")
        #expect(quote.label == "NVDA")
        #expect(quote.name == "NVIDIA Corporation")
    }

    @Test func cryptoDayIsTheUTCDayAndNeverCloses() throws {
        let quote = try parseFixture("btc-1d")
        #expect(quote.day.regular == date(1_795_564_800)...date(1_795_651_140))
        #expect(quote.points.count == 269)
        #expect(quote.isTrading(at: date(1_795_564_800 + 3 * 3600)))
        // The day ends at 23:59 UTC, but crypto trades through the gap.
        #expect(quote.isTrading(at: date(1_795_651_170)))
        // A day Yahoo hasn't rolled forward reads closed: futures and currencies report 24-hour days too,
        // and they close on weekends.
        #expect(!quote.isTrading(at: date(1_795_564_800 + 86_400)))
        #expect(!quote.isTrading(at: date(1_795_564_800 + 3 * 86_400)))
    }

    @Test func fundWithoutIntradayPointsIsStillAQuote() throws {
        let quote = try parseFixture("fund-no-points")
        #expect(quote.symbol == "VFIAX")
        #expect(quote.name == "VFIAX")
        #expect(quote.price == 662.31)
        #expect(quote.points.isEmpty)
    }

    @Test func nullClosesAreDroppedInOrder() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":3,"chartPreviousClose":1,
        "currentTradingPeriod":{"regular":{"start":100,"end":200}}},
        "timestamp":[100,110,120,130],"indicators":{"quote":[{"close":[1,null,2,3]}]}}],"error":null}}
        """
        let quote = try Quote.parse(Data(json.utf8))
        #expect(quote.points.map(\.price) == [1, 2, 3])
        #expect(quote.decimals == 2)
    }

    @Test func malformedJSONIsUnreadable() {
        #expect(throws: QuoteError.unreadable) { try Quote.parse(Data("{\"chart\":".utf8)) }
        #expect(throws: QuoteError.unreadable) { try Quote.parse(Data("<html>".utf8)) }
    }

    @Test func indexWithoutExtendedHoursTradesOnlyInTheRegularSession() throws {
        let quote = try parseFixture("gspc-1d")
        let start = 1_795_617_000.0, end = 1_795_640_400.0
        #expect(quote.current.extended == nil)
        // The bar stamped at the closing bell is the index's close when there are no extended hours.
        #expect(quote.points.allSatisfy { $0.session == .regular })
        #expect(quote.points.last?.time == date(end))
        #expect(quote.phase(at: date(start - 1)) == .closed)
        #expect(quote.phase(at: date(start)) == .open)
        #expect(quote.phase(at: date(end - 1)) == .open)
        #expect(quote.phase(at: date(end)) == .closed)
    }

    @Test func afterHoursTradesStayOutOfTheDaysChange() throws {
        let quote = try parseFixture("nvda-prepost")
        #expect(quote.points.count { $0.session == .preMarket } == 66)
        #expect(quote.points.count { $0.session == .afterHours } == 26)
        #expect(quote.points.count == 170)
        #expect(quote.points.last?.price == 149.5)
        #expect(quote.price == 149.3)
        #expect(abs(quote.changeFraction - (149.3 - 155.38) / 155.38) < 1e-12)
        let trade = try #require(quote.extendedTrade)
        #expect(trade.session == .afterHours)
        #expect(trade.price == 149.5)
        #expect(abs(trade.fraction - (149.5 / 149.3 - 1)) < 1e-12)
        #expect(quote.headline == (149.5, trade.fraction, true))
        // The after-hours tail follows its own gain while the day's stretches stay down.
        #expect(quote.lineRises(in: .afterHours))
        #expect(!quote.lineRises(in: .regular))
        #expect(!quote.lineRises(in: .preMarket))
    }

    @Test func barStampedAtTheClosingBellIsAfterHours() throws {
        // Bars are stamped at the start of their 5 minutes: NVDA's 4:00 PM bar traded at 149.51, not at
        // the 149.30 close.
        let quote = try parseFixture("nvda-prepost")
        let bell = try #require(quote.points.first { $0.time == quote.day.regular.upperBound })
        #expect(bell.price == 149.51)
        #expect(bell.session == .afterHours)
    }

    @Test func overnightRolloverKeepsTheDaysDataInPlace() throws {
        // Overnight Yahoo moves currentTradingPeriod to the next trading day while the points are still
        // the last day's. tradingPeriods keeps describing the points.
        let quote = try Quote.parse(fixture("nvda-prepost", shiftingCurrentPeriodBy: 86_400))
        let sameDay = try parseFixture("nvda-prepost")
        #expect(quote.points == sameDay.points)
        #expect(quote.extendedTrade == sameDay.extendedTrade)
        #expect(Sparkline.layout(quote) == Sparkline.layout(sameDay))
        #expect(quote.phase(at: date(1_795_597_200 + 86_400)) == .preMarket)
        #expect(quote.current.nextOpen(after: date(1_795_660_000)) == date(1_795_597_200 + 86_400))
    }

    @Test func missingDayHoursOvernightKeepThePointsInPlace() throws {
        // Without tradingPeriods, the moved currentTradingPeriod would put every point before the next
        // pre-market. The points' own span places them instead, untagged.
        let quote = try Quote.parse(fixture("nvda-prepost", shiftingCurrentPeriodBy: 86_400, droppingDayHours: true))
        let xs = Sparkline.layout(quote).map(\.x)
        #expect(Set(xs).count == quote.points.count)
        #expect(xs.first == 0 && xs.last == 1)
        #expect(quote.points.allSatisfy { $0.session == .regular })
        #expect(quote.extendedTrade == nil)
    }

    @Test func missingDayHoursSameDayUseTheCurrentHours() throws {
        let quote = try Quote.parse(fixture("nvda-prepost", shiftingCurrentPeriodBy: 0, droppingDayHours: true))
        #expect(quote.points == (try parseFixture("nvda-prepost")).points)
    }

    @Test func preMarketPointsDuringTheSessionAreNotTheHeadline() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":104,"chartPreviousClose":100,
        "hasPrePostMarketData":true,"currentTradingPeriod":{"pre":{"start":0,"end":100},
        "regular":{"start":100,"end":200},"post":{"start":200,"end":300}}},
        "timestamp":[10,20,100,110],"indicators":{"quote":[{"close":[101,102,103,104]}]}}],"error":null}}
        """
        let quote = try Quote.parse(Data(json.utf8))
        #expect(quote.points.map(\.session) == [.preMarket, .preMarket, .regular, .regular])
        #expect(quote.extendedTrade == nil)
        #expect(quote.headline == (104, 0.04, false))
    }

    @Test func phasesFollowTheTradingPeriods() throws {
        let quote = try parseFixture("nvda-prepost")
        let preStart = 1_795_597_200.0, start = 1_795_617_000.0, end = 1_795_640_400.0, postEnd = 1_795_654_800.0
        #expect(quote.phase(at: date(preStart - 1)) == .closed)
        #expect(quote.phase(at: date(preStart)) == .preMarket)
        #expect(quote.phase(at: date(start - 1)) == .preMarket)
        #expect(quote.phase(at: date(start)) == .open)
        #expect(quote.phase(at: date(end - 1)) == .open)
        // The closing bell ends the session, matching how the bar stamped then is tagged.
        #expect(quote.phase(at: date(end)) == .afterHours)
        #expect(quote.phase(at: date(postEnd - 1)) == .afterHours)
        #expect(quote.phase(at: date(postEnd)) == .closed)
    }

    @Test func preMarketTradesMoveAgainstTheLastRegularClose() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":100,"chartPreviousClose":100,
        "hasPrePostMarketData":true,"currentTradingPeriod":{"pre":{"start":0,"end":100},
        "regular":{"start":100,"end":200},"post":{"start":200,"end":300}}},
        "timestamp":[10,20,30],"indicators":{"quote":[{"close":[101,102,103]}]}}],"error":null}}
        """
        let quote = try Quote.parse(Data(json.utf8))
        #expect(quote.points.allSatisfy { $0.session == .preMarket })
        #expect(quote.price == 100)
        #expect(quote.changeFraction == 0)
        let trade = try #require(quote.extendedTrade)
        #expect(trade.session == .preMarket)
        #expect(trade.price == 103)
        #expect(abs(trade.fraction - 0.03) < 1e-12)
        #expect(quote.lineRises(in: .preMarket))
    }

    @Test func fallingPreMarketLineIsDrawnFalling() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":100,"chartPreviousClose":100,
        "hasPrePostMarketData":true,"currentTradingPeriod":{"pre":{"start":0,"end":100},
        "regular":{"start":100,"end":200},"post":{"start":200,"end":300}}},
        "timestamp":[10,20],"indicators":{"quote":[{"close":[99.5,99]}]}}],"error":null}}
        """
        let quote = try Quote.parse(Data(json.utf8))
        #expect(quote.change == 0)
        #expect(!quote.lineRises(in: .preMarket))
    }
}

@Suite struct FormatTests {
    let us = Locale(identifier: "en_US")

    @Test func captionMeasuresTheHighFromTheLatestTradeAfterHours() throws {
        // The row shows the 149.50 after-hours trade, so the caption measures from it, not the 149.30
        // close (which would read 38.7%).
        let entry = Entry(quote: try parseFixture("nvda-prepost"), fetchedAt: .now)
        #expect(Format.caption(entry, stale: false) == "38.6% below high")
    }

    @Test func captionMeasuresTheHighFromTheLatestTradeBeforeTheOpen() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":100,"chartPreviousClose":100,
        "fiftyTwoWeekHigh":110,"hasPrePostMarketData":true,"currentTradingPeriod":{"pre":{"start":0,"end":100},
        "regular":{"start":100,"end":200},"post":{"start":200,"end":300}}},
        "timestamp":[10],"indicators":{"quote":[{"close":[101]}]}}],"error":null}}
        """
        let entry = Entry(quote: try Quote.parse(Data(json.utf8)), fetchedAt: .now)
        #expect(Format.caption(entry, stale: false) == "8.2% below high")
    }

    @Test func captionShowsTheDistanceBelowTheHighDuringTheSession() throws {
        let entry = Entry(quote: try parseFixture("gspc-1d"), fetchedAt: .now)
        #expect(Format.caption(entry, stale: false) == "8.4% below high")
    }

    @Test func captionPrefersTheErrorThenTheLastUpdate() throws {
        let fetchedAt = Date(timeIntervalSince1970: 1_795_640_400)
        var entry = Entry(quote: try parseFixture("nvda-prepost"), fetchedAt: fetchedAt)
        #expect(Format.caption(entry, stale: true, now: fetchedAt) == "Updated \(fetchedAt.formatted(date: .omitted, time: .shortened))")
        entry.error = .unreachable
        #expect(Format.caption(entry, stale: true, now: fetchedAt) == "Can't reach Yahoo")
    }

    @Test func updatedShowsTheDateOnceItIsNotToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let friday = Date(timeIntervalSince1970: 1_795_640_400)
        #expect(Format.updated(friday, now: friday.addingTimeInterval(3600), calendar: calendar).hasPrefix("Updated ")
            && !Format.updated(friday, now: friday.addingTimeInterval(3600), calendar: calendar).contains("Nov"))
        #expect(Format.updated(friday, now: friday.addingTimeInterval(3 * 86_400), calendar: calendar).contains("Nov"))
    }

    @Test func priceGroupsThousandsAndUsesPriceHintDecimals() {
        #expect(Format.price(7182.78, decimals: 2, locale: us) == "7,182.78")
        #expect(Format.price(60049.4712, decimals: 2, locale: us) == "60,049.47")
        #expect(Format.price(0.123456, decimals: 4, locale: us) == "0.1235")
        #expect(Format.price(149.3, decimals: 2, locale: us) == "149.30")
    }

    @Test func distanceBelowTheFiftyTwoWeekHigh() throws {
        let quote = try parseFixture("gspc-1d")
        #expect(quote.fiftyTwoWeekHigh == 7844.52)
        #expect(Format.belowHigh(price: quote.price, high: 7844.52) == "8.4% below high")
        #expect(Format.belowHigh(price: 100, high: 100) == "At high")
        #expect(Format.belowHigh(price: 101, high: 100) == "At high")
        #expect(Format.belowHigh(price: 50, high: 0) == nil)
        #expect(try parseFixture("fund-no-points").fiftyTwoWeekHigh == nil)
    }

    @Test func percentHasASignAndATrueMinus() {
        #expect(Format.percent(0.012) == "+1.20%")
        #expect(Format.percent(-0.0025) == "\u{2212}0.25%")
        #expect(Format.percent(-0.00001) == "+0.00%")
        #expect(Format.percent(0) == "+0.00%")
    }

    @Test func searchURLEncodesTheLabel() {
        #expect(Format.searchURL(for: "NVDA").absoluteString == "https://www.google.com/search?q=NVDA%20stock")
        #expect(Format.searchURL(for: "S&P 500").absoluteString == "https://www.google.com/search?q=S%26P%20500%20stock")
    }

    @Test func statusMapsToErrors() {
        #expect(QuoteError(status: 200) == nil)
        #expect(QuoteError(status: 404) == .notFound)
        #expect(QuoteError(status: 429) == .rateLimited)
        #expect(QuoteError(status: 503) == .http(503))
    }

    @Test func onlyNetworkAndServerErrorsAreRetriedSoon() {
        #expect(QuoteError.unreachable.isTransient)
        #expect(QuoteError.http(503).isTransient)
        #expect(!QuoteError.http(403).isTransient)
        #expect(!QuoteError.http(400).isTransient)
        #expect(!QuoteError.notFound.isTransient)
    }

    @Test func changeThatRoundsToZeroIsNotDown() {
        #expect(Format.percent(-0.00004) == "+0.00%")
        #expect(!Format.isDown(-0.00004))
        #expect(Format.isDown(-0.00005))
        #expect(Format.percent(-0.00005) == "\u{2212}0.01%")
    }

    @Test func summaryReadsDirectionAndMarketState() throws {
        let quote = try parseFixture("gspc-1d")
        let summary = Format.summary(quote, phase: .closed, stale: false)
        #expect(summary.hasPrefix("S&P 500 "))
        #expect(summary.hasSuffix(", down 0.25% today, market closed"))
    }

    @Test func afterHoursSummaryLeadsWithTheLatestTradeAndKeepsTheDay() throws {
        let quote = try parseFixture("nvda-prepost")
        let summary = Format.summary(quote, phase: .afterHours, stale: false)
        #expect(summary == "NVDA 149.50 after hours, up 0.13% from the 149.30 close, down 3.91% today")
        let closed = Format.summary(quote, phase: .closed, stale: false)
        #expect(closed == "NVDA 149.50 after hours, up 0.13% from the 149.30 close, down 3.91% today, market closed")
    }
}
