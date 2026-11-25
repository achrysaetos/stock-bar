import Foundation
import Observation

/// What Stock Bar knows about one symbol. A quote can outlive later failed fetches, so old numbers
/// stay on screen, dimmed, next to the error.
struct Entry: Equatable, Sendable {
    var quote: Quote?
    var error: QuoteError?
    /// The last successful fetch.
    var fetchedAt: Date?

    func isStale(at now: Date) -> Bool {
        guard let quote, let fetchedAt else { return false }
        return quote.isTrading(at: now) && now.timeIntervalSince(fetchedAt) > 5 * 60
    }
}

enum AddError: Error, Equatable {
    case duplicate(String)
    case lookup(QuoteError)

    var message: String {
        switch self {
        case .duplicate(let symbol): "\(symbol) is already in the list."
        case .lookup(let error): error.message
        }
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

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var sleeper: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, fetch: @escaping Fetch = Yahoo.fetch) {
        self.defaults = defaults
        self.fetch = fetch
        var saved: [String] = []
        for symbol in (defaults.stringArray(forKey: "symbols") ?? []).map(Self.normalize)
        where !symbol.isEmpty && !saved.contains(symbol) {
            saved.append(symbol)
        }
        let symbols = saved.isEmpty ? Self.defaultSymbols : saved
        let savedPin = defaults.string(forKey: "pinned").map(Self.normalize) ?? "^GSPC"
        self.symbols = symbols
        pinned = symbols.contains(savedPin) ? savedPin : symbols[0]
    }

    static func normalize(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: Polling

    /// Starts the one polling loop. Calling it again does nothing.
    func start() {
        guard loop == nil else { return }
        loop = Task {
            while !Task.isCancelled {
                let delay = await fetchRound()
                await pause(for: delay)
            }
        }
    }

    /// Ends the current wait so the next round starts now. A round already running counts as the
    /// refresh, so overlapping calls never start a second round.
    func refresh() {
        sleeper?.cancel()
    }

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
        let rateLimited = results.contains { $0.1 == .failure(.rateLimited) }
        return Self.delay(after: Array(entries.values), rateLimited: rateLimited, now: now)
    }

    /// One minute while any market is trading, extended hours included (or before anything has
    /// loaded), 15 minutes when all are closed, and 5 minutes after Yahoo rate-limits a request.
    nonisolated static func delay(after entries: [Entry], rateLimited: Bool, now: Date) -> Duration {
        if rateLimited { return .seconds(5 * 60) }
        let quotes = entries.compactMap(\.quote)
        if quotes.isEmpty || quotes.contains(where: { $0.isTrading(at: now) }) { return .seconds(60) }
        return .seconds(15 * 60)
    }

    private func pause(for delay: Duration) async {
        let sleeper = Task { _ = try? await Task.sleep(for: delay) }
        self.sleeper = sleeper
        await sleeper.value
        self.sleeper = nil
    }

    // MARK: Symbol list

    /// Looks the symbol up first and adds it only if Yahoo knows it.
    func add(_ input: String) async -> AddError? {
        let symbol = Self.normalize(input)
        guard !symbol.isEmpty else { return nil }
        guard !symbols.contains(symbol) else { return .duplicate(symbol) }
        let quote: Quote
        do throws(QuoteError) {
            quote = try await fetch(symbol)
        } catch {
            return .lookup(error)
        }
        guard !symbols.contains(symbol) else { return .duplicate(symbol) }
        entries[symbol] = Entry(quote: quote, error: nil, fetchedAt: .now)
        symbols.append(symbol)
        save()
        return nil
    }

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
