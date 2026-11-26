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
        #expect(quote.session == date(1_795_617_000)...date(1_795_640_400))
        #expect(quote.change < 0)
        #expect(abs(quote.changeFraction - (7182.78 - 7201.09) / 7201.09) < 1e-12)
    }

    @Test func stockUsesItsSymbolAsLabel() throws {
        let quote = try parseFixture("nvda-1d")
        #expect(quote.label == "NVDA")
        #expect(quote.name == "NVIDIA Corporation")
    }

    @Test func cryptoSessionIsTheUTCDay() throws {
        let quote = try parseFixture("btc-1d")
        #expect(quote.session == date(1_795_564_800)...date(1_795_651_140))
        #expect(quote.points.count == 269)
        #expect(quote.isTrading(at: date(1_795_564_800 + 3 * 3600)))
        #expect(!quote.isTrading(at: date(1_795_651_141)))
        #expect(!quote.isTrading(at: date(1_795_564_799)))
    }

    @Test func unknownSymbolIsNotFound() throws {
        #expect(throws: QuoteError.notFound) { try parseFixture("not-found") }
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
        let quote = try parseFixture("gspc-prepost")
        let start = 1_795_617_000.0, end = 1_795_640_400.0
        #expect(quote.extendedHours == nil)
        #expect(quote.preCount == 0 && quote.postCount == 0)
        #expect(quote.extendedTrade == nil)
        #expect(quote.phase(at: date(start - 1)) == .closed)
        #expect(quote.phase(at: date(start)) == .open)
        #expect(quote.phase(at: date(end)) == .open)
        #expect(quote.phase(at: date(end + 1)) == .closed)
    }

    @Test func afterHoursTradesStayOutOfTheDaysChange() throws {
        let quote = try parseFixture("nvda-prepost")
        #expect(quote.preCount == 66)
        #expect(quote.postCount == 25)
        #expect(quote.points.count == 170)
        #expect(quote.points.last?.price == 149.5)
        #expect(quote.price == 149.3)
        #expect(abs(quote.changeFraction - (149.3 - 155.38) / 155.38) < 1e-12)
        let trade = try #require(quote.extendedTrade)
        #expect(trade.phase == .afterHours)
        #expect(trade.price == 149.5)
        #expect(abs(trade.fraction - (149.5 / 149.3 - 1)) < 1e-12)
        // The after-hours tail follows its own gain while the day's stretches stay down.
        #expect(quote.lineRises(in: .afterHours))
        #expect(!quote.lineRises(in: .open))
        #expect(!quote.lineRises(in: .preMarket))
    }

    @Test func phasesFollowTheTradingPeriods() throws {
        let quote = try parseFixture("nvda-prepost")
        let preStart = 1_795_597_200.0, start = 1_795_617_000.0, end = 1_795_640_400.0, postEnd = 1_795_654_800.0
        #expect(quote.phase(at: date(preStart - 1)) == .closed)
        #expect(quote.phase(at: date(preStart)) == .preMarket)
        #expect(quote.phase(at: date(start - 1)) == .preMarket)
        #expect(quote.phase(at: date(start)) == .open)
        #expect(quote.phase(at: date(end)) == .open)
        #expect(quote.phase(at: date(end + 1)) == .afterHours)
        #expect(quote.phase(at: date(postEnd)) == .afterHours)
        #expect(quote.phase(at: date(postEnd + 1)) == .closed)
    }

    @Test func preMarketTradesMoveAgainstTheLastRegularClose() throws {
        let json = """
        {"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":100,"chartPreviousClose":100,
        "hasPrePostMarketData":true,"currentTradingPeriod":{"pre":{"start":0,"end":100},
        "regular":{"start":100,"end":200},"post":{"start":200,"end":300}}},
        "timestamp":[10,20,30],"indicators":{"quote":[{"close":[101,102,103]}]}}],"error":null}}
        """
        let quote = try Quote.parse(Data(json.utf8))
        #expect(quote.preCount == 3)
        #expect(quote.price == 100)
        #expect(quote.changeFraction == 0)
        let trade = try #require(quote.extendedTrade)
        #expect(trade.phase == .preMarket)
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

    @Test func priceGroupsThousandsAndUsesPriceHintDecimals() {
        #expect(Format.price(7182.78, decimals: 2, locale: us) == "7,182.78")
        #expect(Format.price(60049.4712, decimals: 2, locale: us) == "60,049.47")
        #expect(Format.price(0.123456, decimals: 4, locale: us) == "0.1235")
        #expect(Format.price(149.3, decimals: 2, locale: us) == "149.30")
    }

    @Test func distanceBelowTheFiftyTwoWeekHigh() throws {
        let quote = try parseFixture("gspc-1d")
        #expect(quote.fiftyTwoWeekHigh == 7844.52)
        #expect(Format.belowHigh(price: quote.price, high: 7844.52) == "8.4% below 52w high")
        #expect(Format.belowHigh(price: 100, high: 100) == "At 52w high")
        #expect(Format.belowHigh(price: 101, high: 100) == "At 52w high")
        #expect(Format.belowHigh(price: 50, high: 0) == nil)
        #expect(try parseFixture("fund-no-points").fiftyTwoWeekHigh == nil)
    }

    @Test func percentHasASignAndATrueMinus() {
        #expect(Format.percent(0.012) == "+1.20%")
        #expect(Format.percent(-0.0025) == "\u{2212}0.25%")
        #expect(Format.percent(-0.00001) == "+0.00%")
        #expect(Format.percent(0) == "+0.00%")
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
        #expect(summary == "NVDA 149.50 after hours, up 0.13% from the 149.30 close, down 3.91% today, after hours")
    }
}
