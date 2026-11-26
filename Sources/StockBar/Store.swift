import Foundation
import Observation

/// What Stock Bar knows about one symbol. A quote outlives later failed fetches, so the line stays on
/// screen next to the error, and the numbers stay until they go out of date.
struct Entry: Equatable, Sendable {
    var quote: Quote?
    var error: QuoteError?
    /// The last successful fetch.
    var fetchedAt: Date?

    /// Old enough that the numbers may no longer be right: 6 minutes while the market trades, or 20
    /// minutes otherwise. Each is longer than the longest normal wait between fetches (the 5-minute
    /// rate-limit hold, the 15-minute closed poll), so only failing fetches reach it, and a quote from a
    /// past day can't tell whether a new session has started.
    func isStale(at now: Date) -> Bool {
        guard let quote, let fetchedAt else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        return age > (quote.isTrading(at: now) ? 6 : 20) * 60
    }
}

@MainActor @Observable
final class Store {
    typealias Fetch = @Sendable (String) async throws(QuoteError) -> Quote

    static let defaultSymbols = ["^GSPC", "SCHD", "SCHG", "NVDA"]

    /// Never empty, and always contains `pinned`.
    private(set) var symbols: [String]
    private(set) var pinned: String
    private(set) var entries: [String: Entry] = [:]
    private(set) var lastRound: Date?
    private(set) var isRefreshing = false
    /// The time views judge staleness and market hours by. It ticks every 30 seconds, so both change
    /// on screen between fetch rounds.
    private(set) var now = Date.now

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sleeper: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, fetch: @escaping Fetch = Yahoo.fetch) {
        self.defaults = defaults
        self.fetch = fetch
        var saved: [String] = []
        for symbol in (defaults.stringArray(forKey: "symbols") ?? []).map(Self.normalize)
        where !symbol.isEmpty && !saved.contains(symbol) {
            saved.append(symbol)
        }
        let symbols = saved.isEmpty ? Self.defaultSymbols : saved
        let savedPin = defaults.string(forKey: "pinned").map(Self.normalize)
        self.symbols = symbols
        pinned = savedPin.flatMap { symbols.contains($0) ? $0 : nil } ?? symbols[0]
    }

    private static func normalize(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: Polling

    /// Starts the one polling loop and the clock. Calling it again does nothing.
    func start() {
        guard loop == nil else { return }
        loop = Task {
            while true {
                let delay = await fetchRound()
                await pause(for: delay)
            }
        }
        clock = Task {
            while true {
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(5))
                now = .now
            }
        }
    }

    /// Ends the current wait so the next round starts now. A round already running counts as the
    /// refresh, so overlapping calls never start a second round. After Yahoo rate-limits a request, the
    /// 5-minute wait holds.
    func refresh() {
        guard !isRateLimited else { return }
        sleeper?.cancel()
    }

    /// Set from the latest round's results until the next round, which comes after the 5-minute hold.
    var isRateLimited: Bool { entries.values.contains { $0.error == .rateLimited } }

    /// The newest successful fetch, for the footer. A round where every fetch failed doesn't count.
    var lastUpdate: Date? { entries.values.compactMap(\.fetchedAt).max() }

    func refresh(ifOlderThan seconds: TimeInterval) {
        if let lastRound, Date.now.timeIntervalSince(lastRound) < seconds { return }
        refresh()
    }

    /// Fetches every symbol concurrently and returns how long to wait before the next round.
    @discardableResult
    func fetchRound() async -> Duration {
        isRefreshing = true
        defer { isRefreshing = false }
        let fetch = fetch
        let results = await withTaskGroup(of: (String, Result<Quote, QuoteError>).self) { group in
            for symbol in symbols {
                group.addTask {
                    do throws(QuoteError) {
                        return (symbol, .success(try await fetch(symbol)))
                    } catch {
                        return (symbol, .failure(error))
                    }
                }
            }
            var results: [(String, Result<Quote, QuoteError>)] = []
            for await result in group { results.append(result) }
            return results
        }
        let now = Date.now
        // A symbol removed while its fetch was in flight stays removed.
        for (symbol, result) in results where symbols.contains(symbol) {
            switch result {
            case .success(let quote): entries[symbol] = Entry(quote: quote, error: nil, fetchedAt: now)
            case .failure(let error): entries[symbol, default: Entry()].error = error
            }
        }
        lastRound = now
        self.now = now
        return Self.delay(after: Array(entries.values), now: now)
    }

    /// Each entry holds its latest fetch's error, so the round's outcome is read from the entries:
    /// 5 minutes after Yahoo rate-limits a request; 1 minute after a network or server error, or while
    /// any market trades, extended hours included, or before anything has loaded; otherwise 15 minutes,
    /// or less when a market opens sooner. A list of only invalid symbols counts as closed.
    nonisolated static func delay(after entries: [Entry], now: Date) -> Duration {
        if entries.contains(where: { $0.error == .rateLimited }) { return .seconds(5 * 60) }
        if entries.contains(where: { $0.error?.isTransient == true }) { return .seconds(60) }
        let quotes = entries.compactMap(\.quote)
        if entries.isEmpty || quotes.contains(where: { $0.isTrading(at: now) }) { return .seconds(60) }
        let untilOpen = quotes.compactMap { $0.current.nextOpen(after: now)?.timeIntervalSince(now) }.min()
        return .seconds(min(15 * 60, max(1, untilOpen ?? .infinity)))
    }

    private func pause(for delay: Duration) async {
        let sleeper = Task { _ = try? await Task.sleep(for: delay) }
        self.sleeper = sleeper
        await sleeper.value
        self.sleeper = nil
    }

    // MARK: Symbol list

    /// The last symbol can't be removed: the menu bar always shows one.
    func remove(_ symbol: String) {
        guard symbols.count > 1, let index = symbols.firstIndex(of: symbol) else { return }
        symbols.remove(at: index)
        entries[symbol] = nil
        if pinned == symbol { pinned = symbols[0] }
        save()
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.map { symbols[$0] }
        var remaining = symbols.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        remaining.insert(contentsOf: moving, at: destination - source.count { $0 < destination })
        symbols = remaining
        save()
    }

    func pin(_ symbol: String) {
        guard symbols.contains(symbol) else { return }
        pinned = symbol
        save()
    }

    private func save() {
        defaults.set(symbols, forKey: "symbols")
        defaults.set(pinned, forKey: "pinned")
    }
}
