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
}

struct SparklineShape: Shape {
    let values: [CGFloat]

    func path(in rect: CGRect) -> Path {
        Path { path in
            guard values.count >= 2 else { return }
            let step = rect.width / CGFloat(values.count - 1)
            for (index, value) in values.enumerated() {
                let point = CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - value * rect.height)
                index == 0 ? path.move(to: point) : path.addLine(to: point)
            }
        }
    }
}
