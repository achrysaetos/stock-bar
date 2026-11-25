import Foundation
import Testing
@testable import StockBar

private func quote(_ symbol: String, session: ClosedRange<Date> = .distantPast ... .distantPast) -> Quote {
    Quote(symbol: symbol, name: symbol, regularPrice: 10, previousClose: 9, decimals: 2, points: [9, 10], session: session)
}

/// Knows every symbol except the ones listed as failing.
private func stubFetch(failing: [String: QuoteError] = [:]) -> Store.Fetch {
    { symbol throws(QuoteError) in
        if let error = failing[symbol] { throw error }
        return quote(symbol)
    }
}

@MainActor
private func makeStore(
    symbols: [String]? = nil, pinned: String? = nil, fetch: @escaping Store.Fetch = stubFetch()
) -> (Store, UserDefaults) {
    let defaults = UserDefaults(suiteName: "StockBarTests.\(UUID().uuidString)")!
    if let symbols { defaults.set(symbols, forKey: "symbols") }
    if let pinned { defaults.set(pinned, forKey: "pinned") }
    return (Store(defaults: defaults, fetch: fetch), defaults)
}

@MainActor @Suite struct StoreTests {
    @Test func startsWithTheDefaultList() {
        let (store, _) = makeStore()
        #expect(store.symbols == ["^GSPC", "SCHD", "SCHG", "NVDA"])
        #expect(store.pinned == "^GSPC")
    }

    @Test func addTrimsUppercasesAndPersists() async {
        let (store, defaults) = makeStore(symbols: ["NVDA"])
        #expect(await store.add("  tsla \n") == nil)
        #expect(store.symbols == ["NVDA", "TSLA"])
        #expect(store.entries["TSLA"]?.quote?.symbol == "TSLA")
        #expect(defaults.stringArray(forKey: "symbols") == ["NVDA", "TSLA"])
        #expect(Store(defaults: defaults, fetch: stubFetch()).symbols == ["NVDA", "TSLA"])
    }

    @Test func addRejectsDuplicatesWithoutFetching() async {
        let (store, _) = makeStore(symbols: ["NVDA"], fetch: { _ throws(QuoteError) in
            Issue.record("a duplicate should not be looked up")
            throw .unreachable
        })
        #expect(await store.add("nvda") == .duplicate("NVDA"))
        #expect(store.symbols == ["NVDA"])
    }

    @Test func failedLookupAddsNothing() async {
        let (store, defaults) = makeStore(symbols: ["NVDA"], fetch: stubFetch(failing: ["NOPE": .notFound]))
        #expect(await store.add("nope") == .lookup(.notFound))
        #expect(store.symbols == ["NVDA"])
        #expect(store.entries["NOPE"] == nil)
        #expect(defaults.stringArray(forKey: "symbols") == ["NVDA"])
    }

    @Test func removingThePinnedSymbolPinsTheFirstRemaining() {
        let (store, defaults) = makeStore(symbols: ["NVDA", "^GSPC", "SCHD"], pinned: "^GSPC")
        store.remove("^GSPC")
        #expect(store.symbols == ["NVDA", "SCHD"])
        #expect(store.pinned == "NVDA")
        #expect(defaults.string(forKey: "pinned") == "NVDA")
    }

    @Test func theLastSymbolStays() {
        let (store, _) = makeStore(symbols: ["NVDA"])
        store.remove("NVDA")
        #expect(store.symbols == ["NVDA"])
    }

    @Test func savedPinMissingFromTheListFallsBackToTheFirst() {
        let (store, _) = makeStore(symbols: ["nvda", "NVDA ", "schd"], pinned: "^GSPC")
        #expect(store.symbols == ["NVDA", "SCHD"])
        #expect(store.pinned == "NVDA")
    }

    @Test func moveReordersAndPersists() {
        let (store, defaults) = makeStore(symbols: ["A", "B", "C", "D"])
        store.move(fromOffsets: [0], toOffset: 3)
        #expect(store.symbols == ["B", "C", "A", "D"])
        store.move(fromOffsets: [3], toOffset: 0)
        #expect(store.symbols == ["D", "B", "C", "A"])
        #expect(defaults.stringArray(forKey: "symbols") == ["D", "B", "C", "A"])
    }

    @Test func pinIgnoresUnknownSymbols() {
        let (store, _) = makeStore(symbols: ["A", "B"], pinned: "A")
        store.pin("B")
        #expect(store.pinned == "B")
        store.pin("Z")
        #expect(store.pinned == "B")
    }

    @Test func failedFetchKeepsTheLastQuote() async {
        let failing = Failing()
        let (store, _) = makeStore(symbols: ["A"], fetch: { symbol throws(QuoteError) in
            if failing.on { throw .rateLimited }
            return quote(symbol)
        })
        await store.fetchRound()
        failing.on = true
        let delay = await store.fetchRound()
        #expect(store.entries["A"]?.quote == quote("A"))
        #expect(store.entries["A"]?.error == .rateLimited)
        #expect(delay == .seconds(300))
    }
}

private final class Failing: @unchecked Sendable {
    var on = false
}

@Suite struct ScheduleTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    private func entry(open: Bool) -> Entry {
        let session = open ? now.addingTimeInterval(-60)...now.addingTimeInterval(60) : .distantPast ... .distantPast
        return Entry(quote: quote("A", session: session), error: nil, fetchedAt: now)
    }

    @Test func pollsEveryMinuteDuringExtendedHours() {
        var afterHours = quote("A", session: now.addingTimeInterval(-7200)...now.addingTimeInterval(-3600))
        afterHours.extendedHours = now.addingTimeInterval(-9000)...now.addingTimeInterval(3600)
        let entry = Entry(quote: afterHours, error: nil, fetchedAt: now)
        #expect(Store.delay(after: [entry], rateLimited: false, now: now) == .seconds(60))
    }

    @Test func pollsEveryMinuteWhileAnyMarketIsOpen() {
        #expect(Store.delay(after: [entry(open: false), entry(open: true)], rateLimited: false, now: now) == .seconds(60))
    }

    @Test func pollsEveryMinuteUntilSomethingLoads() {
        #expect(Store.delay(after: [Entry(error: .unreachable)], rateLimited: false, now: now) == .seconds(60))
    }

    @Test func pollsEvery15MinutesWhenAllMarketsAreClosed() {
        #expect(Store.delay(after: [entry(open: false)], rateLimited: false, now: now) == .seconds(900))
    }

    @Test func backsOffAfterRateLimiting() {
        #expect(Store.delay(after: [entry(open: true)], rateLimited: true, now: now) == .seconds(300))
    }

    @Test func staleOnlyWhileOpenAndOlderThanFiveMinutes() {
        var open = entry(open: true)
        #expect(!open.isStale(at: now.addingTimeInterval(59)))
        open.fetchedAt = now.addingTimeInterval(-301)
        #expect(open.isStale(at: now))
        var closed = entry(open: false)
        closed.fetchedAt = now.addingTimeInterval(-3600)
        #expect(!closed.isStale(at: now))
    }
}
