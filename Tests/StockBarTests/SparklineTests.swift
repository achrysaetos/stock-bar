import Foundation
import Testing
@testable import StockBar

@Suite struct SparklineTests {
    @Test func rangeTakesInThePreviousClose() {
        // A day spent entirely 5-6% above the previous close sits high, not across the full height.
        let values = Sparkline.normalized(points: [105, 106], previousClose: 100)
        #expect(values.count == 2)
        #expect(values.min()! > 0.5)
        #expect(values[0] < values[1])
    }

    @Test func dayBelowThePreviousCloseSitsLow() {
        let values = Sparkline.normalized(points: [95, 94], previousClose: 100)
        #expect(values.max()! < 0.5)
        #expect(values[0] > values[1])
    }

    @Test func quietDaySpansLittleOfTheHeight() {
        let values = Sparkline.normalized(points: [100, 100.05, 100.1], previousClose: 100)
        let span = values.max()! - values.min()!
        #expect(span < 0.1)
        #expect(values.allSatisfy { (0...1).contains($0) })
    }

    @Test func bigDayFillsTheHeight() {
        let values = Sparkline.normalized(points: [100, 97, 103], previousClose: 100)
        #expect(values.min() == 0)
        #expect(values.max() == 1)
    }

    @Test func fewerThanTwoPointsDrawNothing() {
        #expect(Sparkline.normalized(points: [], previousClose: 100).isEmpty)
        #expect(Sparkline.normalized(points: [101], previousClose: 100).isEmpty)
    }

    @Test func flatLineAtZeroPreviousCloseStaysCentered() {
        #expect(Sparkline.normalized(points: [0, 0], previousClose: 0) == [0.5, 0.5])
    }

    @Test func extendedSegmentsJoinTheRegularSession() {
        let sessions: [Session] = [.preMarket, .preMarket, .preMarket, .regular, .regular, .regular, .regular, .regular, .afterHours, .afterHours]
        let segments = Sparkline.segments(sessions)
        #expect(segments.map(\.indices) == [0...2, 2...7, 7...9])
        #expect(segments.map(\.session) == [.preMarket, .regular, .afterHours])
    }

    @Test func regularOnlyLineIsOneSegment() {
        #expect(Sparkline.segments(Array(repeating: .regular, count: 5)).map(\.indices) == [0...4])
    }

    @Test func singleAfterHoursPointStillJoinsTheLine() {
        let segments = Sparkline.segments([.regular, .regular, .afterHours])
        #expect(segments.map(\.indices) == [0...1, 1...2])
        #expect(segments.map(\.session) == [.regular, .afterHours])
    }

    @Test func singleLeadingPointStillJoinsTheLine() {
        // Thin ETFs often print one pre-market bar.
        let segments = Sparkline.segments([.preMarket, .regular, .regular])
        #expect(segments.map(\.indices) == [0...2])
        #expect(Sparkline.segments([.preMarket, .regular, .afterHours]).map(\.indices) == [0...1, 1...2])
    }

    @Test func fewerThanTwoPointsHaveNoSegments() {
        #expect(Sparkline.segments([]).isEmpty)
        #expect(Sparkline.segments([.preMarket]).isEmpty)
    }

    @Test func pointsSitAtTheirTimeOfDay() {
        let window = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 160)
        let times = [10, 40, 200].map { Date(timeIntervalSince1970: $0) }
        #expect(Sparkline.positions(times: times, window: window) == [0.0625, 0.25, 1])
    }

    @Test func zeroLengthWindowSpacesPointsEvenly() {
        let instant = Date(timeIntervalSince1970: 0)
        let times = [0, 1, 2].map { Date(timeIntervalSince1970: $0) }
        #expect(Sparkline.positions(times: times, window: instant...instant) == [0, 0.5, 1])
    }

    @Test func earlyPreMarketLineStaysAtTheLeft() throws {
        let quote = try parseFixture("nvda-prepost")
        let firstHour = Quote(
            symbol: quote.symbol, name: quote.name, price: quote.price, previousClose: quote.previousClose,
            decimals: quote.decimals, points: Array(quote.points.prefix(12)), day: quote.day, current: quote.current
        )
        let layout = Sparkline.layout(firstHour)
        #expect(layout.count == 12)
        #expect(layout.first!.x == 0)
        // Twelve 5-minute bars from 4:00 AM end at 4:55 AM, under a tenth of the 16-hour day.
        #expect(layout.last!.x < 0.07)
    }

    @Test func closingBellSitsAtItsTimeOfDay() throws {
        let quote = try parseFixture("nvda-prepost")
        let layout = Sparkline.layout(quote)
        let closingBell = try #require(quote.points.firstIndex { $0.session == .afterHours })
        // 4:00 PM is 12 of the 16 hours from 4:00 AM to 8:00 PM.
        #expect(abs(layout[closingBell].x - 0.75) < 1e-9)
    }
}
