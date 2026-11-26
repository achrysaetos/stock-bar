import SwiftUI

struct PanelView: View {
    let store: Store
    private let rowHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.symbols, id: \.self) { symbol in
                    QuoteRow(symbol: symbol, entry: store.entries[symbol])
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

    var body: some View {
        let quote = entry?.quote
        let now = Date.now
        let stale = entry?.isStale(at: now) == true
        let trade = quote?.extendedTrade
        let fraction = trade?.fraction ?? quote?.changeFraction ?? 0
        let trend = Color(nsColor: Format.isDown(fraction) ? StatusImage.fallingColor : StatusImage.risingColor)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(quote?.label ?? symbol).fontWeight(.medium).lineLimit(1)
                if let caption = caption(quote: quote, now: now) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 120, alignment: .leading)

            if let quote {
                let points = Sparkline.layout(quote)
                let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                ZStack {
                    ForEach(Sparkline.segments(count: points.count, preCount: quote.preCount, postCount: quote.postCount), id: \.indices) { segment in
                        SparklineShape(points: points, indices: segment.indices)
                            .stroke(
                                Color(nsColor: quote.lineRises(in: segment.phase) ? StatusImage.risingColor : StatusImage.fallingColor)
                                    .opacity(segment.phase == .open ? 1 : StatusImage.extendedAlpha),
                                style: style
                            )
                    }
                }
                .frame(height: 20)
            } else {
                Spacer()
            }

            VStack(alignment: .trailing, spacing: 1) {
                Text(stale ? Format.placeholder : quote.map { Format.price(trade?.price ?? $0.price, decimals: $0.decimals) } ?? Format.placeholder)
                Text(stale ? Format.placeholder : quote.map { _ in Format.percent(fraction) } ?? " ")
                    .font(.caption)
                    .foregroundStyle(stale ? AnyShapeStyle(.secondary) : AnyShapeStyle(trend))
            }
            .monospacedDigit()
            .frame(minWidth: 70, alignment: .trailing)
        }
        .opacity(entry?.error != nil || stale ? 0.5 : 1)
        .help(entry?.error?.message ?? quote?.name ?? symbol)
    }

    private func caption(quote: Quote?, now: Date) -> String? {
        if let error = entry?.error { return error.message }
        if let entry, entry.isStale(at: now), let fetchedAt = entry.fetchedAt {
            return "Last updated \(fetchedAt.formatted(date: .omitted, time: .shortened))"
        }
        guard let quote else { return nil }
        // Outside regular hours the right side shows the latest trade, so the caption holds the close.
        // Before the open the day's change is zero, so it's left out.
        if let trade = quote.extendedTrade {
            let close = "Close \(Format.price(quote.price, decimals: quote.decimals))"
            return trade.phase == .afterHours ? "\(close) \(Format.percent(quote.changeFraction))" : close
        }
        guard let high = quote.fiftyTwoWeekHigh else { return nil }
        return Format.belowHigh(price: quote.price, high: high)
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
