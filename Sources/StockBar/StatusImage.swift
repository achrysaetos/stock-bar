import AppKit

/// The pinned quote in two rows: label, price and percent change over the day's line, which spans
/// exactly the width of the text above it. Drawn on demand, so label colors follow the menu bar's
/// current appearance.
@MainActor
enum StatusImage {
    private static let height: CGFloat = 22
    private static let gap: CGFloat = 5
    private static let labelFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    private static let lineWidth: CGFloat = 1.2

    static func image(for quote: Quote, dimmed: Bool) -> NSImage {
        let trend: NSColor = quote.change < 0 ? .systemRed : .systemGreen
        let parts: [(String, NSFont, NSColor)] = [
            (quote.label, labelFont, .labelColor),
            (Format.price(quote.price, decimals: quote.decimals), valueFont, .labelColor),
            (Format.percent(quote.changeFraction), valueFont, trend),
        ]
        let widths = parts.map { ($0.0 as NSString).size(withAttributes: [.font: $0.1]).width }
        let width = ceil(widths.reduce(0, +) + gap * CGFloat(parts.count - 1))
        let line = Sparkline.normalized(points: quote.points, previousClose: quote.previousClose)

        return NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            let context = NSGraphicsContext.current?.cgContext
            context?.saveGState()
            if dimmed { context?.setAlpha(0.45) }

            var x: CGFloat = 0
            for ((text, font, color), textWidth) in zip(parts, widths) {
                (text as NSString).draw(at: NSPoint(x: x, y: 8.5), withAttributes: [.font: font, .foregroundColor: color])
                x += textWidth + gap
            }

            if line.count >= 2 {
                // Inset by half the stroke so the round caps land inside the image.
                let inset = lineWidth / 2
                let step = (width - 2 * inset) / CGFloat(line.count - 1)
                let path = NSBezierPath()
                for (index, value) in line.enumerated() {
                    let point = NSPoint(x: inset + CGFloat(index) * step, y: 1.5 + value * 5)
                    index == 0 ? path.move(to: point) : path.line(to: point)
                }
                path.lineWidth = lineWidth
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                trend.setStroke()
                path.stroke()
            }

            context?.restoreGState()
            return true
        }
    }
}
