import CoreGraphics
import SwiftUI

enum Sparkline {
    /// The quote's line in a unit square: x is the time of day across the quote's trading window and
    /// y the price. Fewer than two points draw nothing.
    static func layout(_ quote: Quote) -> [CGPoint] {
        let ys = normalized(points: quote.points.map(\.price), previousClose: quote.previousClose)
        let xs = positions(times: quote.points.map(\.time), window: quote.window)
        return zip(xs, ys).map { CGPoint(x: $0, y: $1) }
    }

    /// The previous close's height on the line's scale, for the dotted reference line drawn across the
    /// whole day. Mid-height when there is nothing to scale against yet.
    static func baseline(_ quote: Quote) -> CGFloat {
        // The scale already takes in the previous close, so appending it leaves the scale unchanged.
        let prices = quote.points.map(\.price) + [quote.previousClose]
        return normalized(points: prices, previousClose: quote.previousClose).last ?? 0.5
    }

    /// Each time's place in the window, 0 at its start and 1 at its end. Times outside it are clamped.
    /// A window with no length spaces the points evenly instead.
    static func positions(times: [Date], window: ClosedRange<Date>) -> [CGFloat] {
        let length = window.upperBound.timeIntervalSince(window.lowerBound)
        guard length > 0 else {
            return times.indices.map { times.count > 1 ? CGFloat($0) / CGFloat(times.count - 1) : 0 }
        }
        return times.map { CGFloat(min(max($0.timeIntervalSince(window.lowerBound) / length, 0), 1)) }
    }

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

/// A horizontal line across the full width at `y`, from 0 at the bottom to 1 at the top.
struct BaselineShape: Shape {
    let y: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY - y * rect.height))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - y * rect.height))
        }
    }
}

struct SparklineShape: Shape {
    /// Points in a unit square, as `Sparkline.layout` returns them.
    let points: [CGPoint]
    let indices: ClosedRange<Int>

    func path(in rect: CGRect) -> Path {
        Path { path in
            for index in indices {
                let point = CGPoint(x: rect.minX + points[index].x * rect.width, y: rect.maxY - points[index].y * rect.height)
                index == indices.lowerBound ? path.move(to: point) : path.addLine(to: point)
            }
        }
    }
}
