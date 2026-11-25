import CoreGraphics
import SwiftUI

enum Sparkline {
    /// Maps each point to 0...1 for drawing. The range always takes in the previous close, so the line
    /// sits above or below where the day started, and spans at least ±1% of it around the data's
    /// midpoint, so a quiet 0.1% day draws as a nearly flat line instead of filling the height.
    /// Fewer than two points draw nothing.
    static func normalized(points: [Double], previousClose: Double) -> [CGFloat] {
        guard points.count >= 2, let low = points.min(), let high = points.max() else { return [] }
        let middle = (low + high) / 2
        let halfSpan = abs(previousClose) * 0.01
        let bottom = min(low, previousClose, middle - halfSpan)
        let top = max(high, previousClose, middle + halfSpan)
        guard top > bottom else { return points.map { _ in 0.5 } }
        return points.map { CGFloat(($0 - bottom) / (top - bottom)) }
    }

    /// The pre-market, regular, and after-hours stretches of a line, as index ranges to stroke. Each
    /// extended stretch reaches into the neighboring regular point so the pieces join.
    static func segments(count: Int, preCount: Int, postCount: Int) -> [(indices: ClosedRange<Int>, isRegular: Bool)] {
        let regularStart = preCount
        let regularEnd = count - postCount - 1
        var segments: [(ClosedRange<Int>, Bool)] = []
        func add(_ lower: Int, _ upper: Int, _ isRegular: Bool) {
            let lower = max(lower, 0), upper = min(upper, count - 1)
            if lower < upper { segments.append((lower...upper, isRegular)) }
        }
        if preCount > 0 { add(0, regularStart, false) }
        add(regularStart, regularEnd, true)
        if postCount > 0 { add(regularEnd, count - 1, false) }
        return segments
    }
}

struct SparklineShape: Shape {
    let values: [CGFloat]
    var indices: ClosedRange<Int>?

    func path(in rect: CGRect) -> Path {
        Path { path in
            guard values.count >= 2 else { return }
            let step = rect.width / CGFloat(values.count - 1)
            for (offset, index) in (indices ?? 0...values.count - 1).enumerated() {
                let point = CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - values[index] * rect.height)
                offset == 0 ? path.move(to: point) : path.addLine(to: point)
            }
        }
    }
}
