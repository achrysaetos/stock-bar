import SwiftUI

struct PanelView: View {
    let store: Store
    /// Opens a link and closes the popover.
    let open: (URL) -> Void
    private let rowHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.symbols, id: \.self) { symbol in
                    QuoteRow(symbol: symbol, entry: store.entries[symbol], now: store.now)
                        .frame(height: rowHeight - 8)
                        .listRowInsets(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
                        .listRowSeparator(.hidden)
                        // In the menu rather than on click: a tap gesture on a row keeps the list from
                        // starting a drag to reorder.
                        .contextMenu {
                            Button("Search Google") {
                                open(Format.searchURL(for: store.entries[symbol]?.quote?.label ?? symbol))
                            }
                            Divider()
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
    let now: Date

    var body: some View {
        let quote = entry?.quote
        let stale = entry?.isStale(at: now) == true
        let headline = quote?.headline
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(quote?.label ?? symbol).fontWeight(.medium).lineLimit(1)
                if let caption = entry.flatMap({ Format.caption($0, stale: stale, now: now) }) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 126, alignment: .leading)

            if let quote {
                let points = Sparkline.layout(quote)
                let style = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
                ZStack {
                    if points.count >= 2 {
                        ForEach(StatusImage.strokes(for: quote), id: \.indices) { stroke in
                            SparklineShape(points: points, indices: stroke.indices)
                                .stroke(Color(nsColor: stroke.color), style: style)
                        }
                    }
                }
                .frame(height: 20)
            } else {
                Spacer()
            }

            VStack(alignment: .trailing, spacing: 1) {
                if let quote, let headline, !stale {
                    Text(Format.price(headline.price, decimals: quote.decimals))
                    Text(Format.percent(headline.fraction))
                        .font(.caption)
                        .foregroundStyle(Color(nsColor: StatusImage.trendColor(headline.fraction)))
                } else {
                    Text(Format.placeholder)
                    Text(quote == nil ? " " : Format.placeholder).font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .frame(minWidth: 70, alignment: .trailing)
        }
        .opacity(entry?.error != nil || stale ? 0.5 : 1)
        .help(entry?.error?.message ?? quote?.name ?? symbol)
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
            parts.append(quote.phase(at: store.now).title)
        }
        if let lastUpdate = store.lastUpdate {
            parts.append(Format.updated(lastUpdate, now: store.now))
        }
        return parts.joined(separator: " · ")
    }
}
