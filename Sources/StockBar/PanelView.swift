import SwiftUI

struct PanelView: View {
    let store: Store
    private let rowHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.symbols, id: \.self) { symbol in
                    QuoteRow(symbol: symbol, entry: store.entries[symbol], isPinned: symbol == store.pinned)
                        .frame(height: rowHeight - 8)
                        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                        .contextMenu {
                            Button("Show in Menu Bar") { store.pin(symbol) }
                                .disabled(symbol == store.pinned)
                            Button("Remove") { store.remove(symbol) }
                                .disabled(store.symbols.count == 1)
                        }
                }
                .onMove { store.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(height: min(CGFloat(store.symbols.count) * rowHeight, 440))
            Divider()
            Footer(store: store)
        }
        .frame(width: 340)
    }
}

struct QuoteRow: View {
    let symbol: String
    let entry: Entry?
    let isPinned: Bool

    var body: some View {
        let quote = entry?.quote
        let now = Date.now
        let trend = Color(nsColor: (quote?.change ?? 0) < 0 ? StatusImage.fallingColor : StatusImage.risingColor)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(quote?.label ?? symbol).fontWeight(.medium).lineLimit(1)
                    if isPinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary).help("Shown in the menu bar")
                    }
                }
                if let caption = caption(quote: quote, now: now) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 120, alignment: .leading)

            if let quote {
                let values = Sparkline.normalized(points: quote.points, previousClose: quote.previousClose)
                let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                ZStack {
                    ForEach(Sparkline.segments(count: values.count, preCount: quote.preCount, postCount: quote.postCount), id: \.indices) { segment in
                        SparklineShape(values: values, indices: segment.indices)
                            .stroke(trend.opacity(segment.isRegular ? 1 : StatusImage.extendedAlpha), style: style)
                    }
                }
                .frame(height: 20)
            } else {
                Spacer()
            }

            VStack(alignment: .trailing, spacing: 1) {
                Text(quote.map { Format.price($0.price, decimals: $0.decimals) } ?? "—")
                Text(quote.map { Format.percent($0.changeFraction) } ?? " ")
                    .font(.caption)
                    .foregroundStyle(trend)
            }
            .monospacedDigit()
            .frame(minWidth: 70, alignment: .trailing)
        }
        .opacity(entry?.error != nil || entry?.isStale(at: now) == true ? 0.5 : 1)
        .help(entry?.error?.message ?? quote?.name ?? symbol)
    }

    private func caption(quote: Quote?, now: Date) -> String? {
        if let error = entry?.error { return error.message }
        if let entry, entry.isStale(at: now), let fetchedAt = entry.fetchedAt {
            return "Last updated \(fetchedAt.formatted(date: .omitted, time: .shortened))"
        }
        if let move = quote?.extendedMove { return "\(move.phase.title) \(Format.percent(move.fraction))" }
        guard let quote, quote.name != quote.label else { return nil }
        return quote.name
    }
}

struct Footer: View {
    let store: Store

    var body: some View {
        HStack(spacing: 10) {
            Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button {
                store.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate, isActive: store.isRefreshing)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("r")
            .help("Refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var status: String {
        var parts: [String] = []
        if let quote = store.entries[store.pinned]?.quote {
            parts.append(quote.phase(at: .now).title)
        }
        if let lastRound = store.lastRound {
            parts.append("Updated \(lastRound.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }
}
