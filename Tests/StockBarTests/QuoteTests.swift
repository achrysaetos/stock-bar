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
        #expect(quote.isOpen(at: date(1_795_564_800 + 3 * 3600)))
        #expect(!quote.isOpen(at: date(1_795_651_141)))
        #expect(!quote.isOpen(at: date(1_795_564_799)))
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
        #expect(quote.points == [1, 2, 3])
        #expect(quote.decimals == 2)
    }

    @Test func malformedJSONIsUnreadable() {
        #expect(throws: QuoteError.unreadable) { try Quote.parse(Data("{\"chart\":".utf8)) }
        #expect(throws: QuoteError.unreadable) { try Quote.parse(Data("<html>".utf8)) }
    }

    @Test func openOnlyWithinTheRegularSession() throws {
        let quote = try parseFixture("gspc-1d")
        let start = 1_795_617_000.0, end = 1_795_640_400.0
        #expect(!quote.isOpen(at: date(start - 1)))
        #expect(quote.isOpen(at: date(start)))
        #expect(quote.isOpen(at: date(start + 3600)))
        #expect(quote.isOpen(at: date(end)))
        #expect(!quote.isOpen(at: date(end + 1)))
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

    @Test func percentHasASignAndATrueMinus() {
        #expect(Format.percent(0.012) == "+1.20%")
        #expect(Format.percent(-0.0025) == "\u{2212}0.25%")
        #expect(Format.percent(-0.00001) == "+0.00%")
        #expect(Format.percent(0) == "+0.00%")
    }

    @Test func summaryReadsDirectionAndMarketState() throws {
        let quote = try parseFixture("gspc-1d")
        let summary = Format.summary(quote, open: false, stale: false)
        #expect(summary.hasPrefix("S&P 500 "))
        #expect(summary.hasSuffix(", down 0.25% today, market closed"))
    }
}
