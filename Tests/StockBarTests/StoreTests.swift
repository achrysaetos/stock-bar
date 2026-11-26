import Foundation
import Testing
@testable import StockBar

private func quote(_ symbol: String, hours: TradingHours = TradingHours(regular: .distantPast ... .distantPast)) -> Quote {
    let points: [Quote.Point] = [
        .init(time: hours.regular.lowerBound, price: 9, session: .regular),
        .init(time: hours.regular.upperBound, price: 10, session: .regular),
    ]
    return Quote(symbol: symbol, name: symbol, price: 10, previousClose: 9, decimals: 2, points: points, day: hours, current: hours)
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

    @Test func refreshDoesNotCutTheRateLimitHoldShort() async throws {
        let calls = Calls()
        let (store, _) = makeStore(symbols: ["A"], fetch: { _ throws(QuoteError) in
            calls.count += 1
            throw .rateLimited
        })
        store.start()
        try await waitUntil { calls.count == 1 && store.isRateLimited }
        store.refresh()
        store.refresh(ifOlderThan: 0)
        try await Task.sleep(for: .milliseconds(200))
        #expect(calls.count == 1)
    }

    @Test func refreshEndsAnOrdinaryWait() async throws {
        let calls = Calls()
        let (store, _) = makeStore(symbols: ["A"], fetch: { symbol throws(QuoteError) in
            calls.count += 1
            return quote(symbol)
        })
        store.start()
        try await waitUntil { calls.count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        store.refresh()
        try await waitUntil { calls.count == 2 }
    }

    @Test func successClearsTheErrorAndFailuresDontCountAsUpdates() async {
        let failing = Failing()
        let (store, _) = makeStore(symbols: ["A"], fetch: { symbol throws(QuoteError) in
            if failing.on { throw .unreachable }
            return quote(symbol)
        })
        failing.on = true
        await store.fetchRound()
        #expect(store.lastUpdate == nil)
        failing.on = false
        await store.fetchRound()
        let updated = store.lastUpdate
        #expect(store.entries["A"]?.error == nil)
        #expect(updated != nil)
        failing.on = true
        await store.fetchRound()
        #expect(store.lastUpdate == updated)
    }
}

private final class Failing: @unchecked Sendable {
    var on = false
}

/// Counts fetches. Each test's store fetches one symbol, so the count is never written concurrently.
private final class Calls: @unchecked Sendable {
    var count = 0
}

@MainActor private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition())
}

@Suite struct ScheduleTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    private func entry(open: Bool) -> Entry {
        let session = open ? now.addingTimeInterval(-60)...now.addingTimeInterval(60) : .distantPast ... .distantPast
        return Entry(quote: quote("A", hours: TradingHours(regular: session)), error: nil, fetchedAt: now)
    }

    @Test func pollsEveryMinuteDuringExtendedHours() {
        let afterHours = quote("A", hours: TradingHours(
            regular: now.addingTimeInterval(-7200)...now.addingTimeInterval(-3600),
            extended: now.addingTimeInterval(-9000)...now.addingTimeInterval(3600)
        ))
        let entry = Entry(quote: afterHours, error: nil, fetchedAt: now)
        #expect(Store.delay(after: [entry], now: now) == .seconds(60))
    }

    @Test func pollsEveryMinuteWhileAnyMarketIsOpen() {
        #expect(Store.delay(after: [entry(open: false), entry(open: true)], now: now) == .seconds(60))
    }

    @Test func pollsEveryMinuteUntilSomethingLoads() {
        #expect(Store.delay(after: [Entry(error: .unreachable)], now: now) == .seconds(60))
    }

    @Test func pollsEvery15MinutesWhenAllMarketsAreClosed() {
        #expect(Store.delay(after: [entry(open: false)], now: now) == .seconds(900))
    }

    @Test func backsOffAfterRateLimiting() {
        var limited = entry(open: true)
        limited.error = .rateLimited
        #expect(Store.delay(after: [entry(open: true), limited], now: now) == .seconds(300))
    }

    @Test func retriesInAMinuteAfterANetworkErrorEvenWhenClosed() {
        // After waking, the first round often fails before Wi-Fi is back, and yesterday's quotes say
        // closed; waiting 15 minutes would leave dashes up into the trading day.
        var offline = entry(open: false)
        offline.error = .unreachable
        #expect(Store.delay(after: [offline], now: now) == .seconds(60))
        offline.error = .http(503)
        #expect(Store.delay(after: [offline], now: now) == .seconds(60))
    }

    @Test func onlyInvalidSymbolsPollAsIfClosed() {
        #expect(Store.delay(after: [Entry(error: .notFound), Entry(error: .unreadable)], now: now) == .seconds(900))
    }

    @Test func missingSymbolDoesNotSpeedUpPolling() {
        #expect(Store.delay(after: [entry(open: false), Entry(error: .notFound)], now: now) == .seconds(900))
    }

    @Test func closedWaitEndsAtTheNextOpen() {
        let opensSoon = quote("A", hours: TradingHours(regular: now.addingTimeInterval(600)...now.addingTimeInterval(9000)))
        #expect(Store.delay(after: [Entry(quote: opensSoon, fetchedAt: now)], now: now) == .seconds(600))
    }

    @Test func aroundTheClockMarketsNeverClose() {
        // BTC's day runs 00:00 to 23:59 UTC; the minute between must not count as closed.
        let day = now...now.addingTimeInterval(86_340)
        let crypto = quote("BTC-USD", hours: TradingHours(regular: day))
        #expect(crypto.isTrading(at: now.addingTimeInterval(86_370)))
    }

    @Test func staleAfterSixMinutesWhileOpen() {
        var open = entry(open: true)
        // Past the 5-minute rate-limit hold, so healthy symbols don't flash dashes just before its retry.
        open.fetchedAt = now.addingTimeInterval(-359)
        #expect(!open.isStale(at: now))
        open.fetchedAt = now.addingTimeInterval(-361)
        #expect(open.isStale(at: now))
    }

    @Test func staleAfterSixMinutesDuringAfterHours() {
        let afterHours = quote("A", hours: TradingHours(
            regular: now.addingTimeInterval(-7200)...now.addingTimeInterval(-3600),
            extended: now.addingTimeInterval(-9000)...now.addingTimeInterval(3600)
        ))
        #expect(Entry(quote: afterHours, fetchedAt: now.addingTimeInterval(-361)).isStale(at: now))
    }

    @Test func staleAfterTwentyMinutesWhileClosed() {
        // A closed market is fetched every 15 minutes, so a 20-minute-old quote means fetches are failing,
        // as after a weekend offline, when Friday's quote can't tell that Monday has started.
        var closed = entry(open: false)
        closed.fetchedAt = now.addingTimeInterval(-16 * 60)
        #expect(!closed.isStale(at: now))
        closed.fetchedAt = now.addingTimeInterval(-21 * 60)
        #expect(closed.isStale(at: now))
    }
}
