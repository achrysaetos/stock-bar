import AppKit

/// The pinned quote: label, price and percent change stacked in a column (the latest pre-market or
/// after-hours trade and its move from the close, outside regular hours), beside the day's line
/// drawn at nearly the full menu bar height. Drawn on demand, so label colors follow the menu bar's
/// current appearance.
@MainActor
enum StatusImage {
    private static let height: CGFloat = 22
    private static let gap: CGFloat = 4
    private static let lineLength: CGFloat = 44
    private static let lineWidth: CGFloat = 1.2
    private static let labelFont = NSFont.systemFont(ofSize: 7, weight: .semibold)
    private static let priceFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)
    private static let percentFont = NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)
    /// diff-bar's removed and added colors, so the bars read as one set.
    static let fallingColor = NSColor(srgbRed: 0.80, green: 0.47, blue: 0.38, alpha: 0.85)
    static let risingColor = NSColor(srgbRed: 0.58, green: 0.69, blue: 0.45, alpha: 0.85)
    /// Pre-market and after-hours stretches of the line are drawn fainter than the regular session.
    static let extendedAlpha: CGFloat = 0.4

    /// A stale quote keeps its line but shows dashes for the price and percent.
    static func image(for quote: Quote, stale: Bool) -> NSImage {
        // Outside regular hours the latest trade leads. The asterisk marks its move as not the day's
        // change; the line's faint stretches show which session it's from.
        let trade = quote.extendedTrade
        let label = trade == nil ? quote.label : quote.label + "*"
        let price = trade?.price ?? quote.price
        let fraction = trade?.fraction ?? quote.changeFraction
        let falling = Format.isDown(fraction)
        let lineRises = quote.lineRises
        let rows: [(String, NSFont, CGFloat)] = [
            (label, labelFont, 14),
            (stale ? Format.placeholder : Format.price(price, decimals: quote.decimals), priceFont, 6.5),
            (stale ? Format.placeholder : Format.percent(fraction), percentFont, -1),
        ]
        let textWidth = ceil(rows.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]).width }.max() ?? 0)
        let width = textWidth + gap + lineLength
        let line = Sparkline.layout(quote)

        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            // Colors are made here, not above: deriving one (withAlphaComponent) outside drawing fixes it
            // to the app's appearance instead of the menu bar's.
            let trend = stale ? NSColor.labelColor : falling ? fallingColor : risingColor
            let lineColor = lineRises ? risingColor : fallingColor
            let colors = [NSColor.labelColor.withAlphaComponent(0.65), .labelColor, trend]
            for ((text, font, y), color) in zip(rows, colors) {
                (text as NSString).draw(at: NSPoint(x: 0, y: y), withAttributes: [.font: font, .foregroundColor: color])
            }
            guard line.count >= 2 else { return true }
            // Inset by half the stroke so the round caps land inside the image.
            let inset = lineWidth / 2
            let left = textWidth + gap + inset
            let drawnLength = lineLength - 2 * inset
            let bottom: CGFloat = 3
            let span: CGFloat = 16
            for (indices, isRegular) in Sparkline.segments(count: line.count, preCount: quote.preCount, postCount: quote.postCount) {
                let path = NSBezierPath()
                for index in indices {
                    let point = NSPoint(x: left + line[index].x * drawnLength, y: bottom + line[index].y * span)
                    index == indices.lowerBound ? path.move(to: point) : path.line(to: point)
                }
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                (isRegular ? lineColor : lineColor.withAlphaComponent(extendedAlpha)).setStroke()
                path.stroke()
            }
            return true
        }
    }
}
