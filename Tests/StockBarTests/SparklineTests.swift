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
        let segments = Sparkline.segments(count: 10, preCount: 3, postCount: 2)
        #expect(segments.map(\.indices) == [0...3, 3...7, 7...9])
        #expect(segments.map(\.isRegular) == [false, true, false])
    }

    @Test func regularOnlyLineIsOneSegment() {
        let segments = Sparkline.segments(count: 5, preCount: 0, postCount: 0)
        #expect(segments.map(\.indices) == [0...4])
    }

    @Test func preMarketOnlyLineIsOneFaintSegment() {
        let segments = Sparkline.segments(count: 4, preCount: 4, postCount: 0)
        #expect(segments.map(\.indices) == [0...3])
        #expect(segments.map(\.isRegular) == [false])
    }
}
