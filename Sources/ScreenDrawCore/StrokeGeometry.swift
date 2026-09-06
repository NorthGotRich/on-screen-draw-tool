import CoreGraphics
import Foundation

extension Stroke {
    /// Shortest distance from `point` to this stroke's rendered outline.
    public func distance(to point: CGPoint) -> CGFloat {
        if kind == .text {
            return Self.distance(from: point, toRect: textFrame)
        }

        guard let shape else {
            return Self.distance(from: point, toPathThrough: points, closed: false)
        }

        switch shape {
        case let .line(from, to):
            return Self.distance(from: point, toSegment: from, to)
        case let .arrow(from, to):
            let wings = arrowheadPoints(from: from, to: to, width: width)
            return min(
                Self.distance(from: point, toSegment: from, to),
                Self.distance(from: point, toSegment: to, wings.0),
                Self.distance(from: point, toSegment: to, wings.1)
            )
        case let .rectangle(rect):
            return Self.distance(from: point, toPathThrough: Self.corners(of: rect), closed: true)
        case let .polygon(corners):
            return Self.distance(from: point, toPathThrough: corners, closed: true)
        case let .polyline(corners):
            return Self.distance(from: point, toPathThrough: corners, closed: false)
        case let .ellipse(rect):
            return Self.distance(from: point, toPathThrough: Self.samples(of: rect), closed: true)
        }
    }

    static func distance(from point: CGPoint, toRect rect: CGRect) -> CGFloat {
        if rect.contains(point) { return 0 }
        let clamped = CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
        return hypot(point.x - clamped.x, point.y - clamped.y)
    }

    static func corners(of rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    /// Polyline approximation of an ellipse, accurate enough for hit testing.
    static func samples(of rect: CGRect, count: Int = 64) -> [CGPoint] {
        guard count > 2 else { return [] }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let semiMajor = rect.width / 2
        let semiMinor = rect.height / 2

        return (0..<count).map { step in
            let angle = CGFloat(step) / CGFloat(count) * 2 * .pi
            return CGPoint(
                x: center.x + cos(angle) * semiMajor,
                y: center.y + sin(angle) * semiMinor
            )
        }
    }

    static func distance(from point: CGPoint, toPathThrough path: [CGPoint], closed: Bool) -> CGFloat {
        guard let first = path.first else { return .greatestFiniteMagnitude }
        guard path.count > 1 else { return distance(from: point, toSegment: first, first) }

        var shortest = CGFloat.greatestFiniteMagnitude
        for index in 0..<(path.count - 1) {
            shortest = min(shortest, distance(from: point, toSegment: path[index], path[index + 1]))
        }
        if closed, let last = path.last {
            shortest = min(shortest, distance(from: point, toSegment: last, first))
        }
        return shortest
    }

    static func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy

        guard lengthSquared > 0 else {
            return hypot(point.x - start.x, point.y - start.y)
        }

        var t = ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared
        t = max(0, min(1, t))

        let closestX = start.x + t * dx
        let closestY = start.y + t * dy
        return hypot(point.x - closestX, point.y - closestY)
    }
}

extension DrawingState {
    /// Removes every stroke whose outline passes within `radius` of `point`.
    /// Returns the number of strokes erased.
    @discardableResult
    public mutating func eraseStrokes(near point: CGPoint, radius: CGFloat) -> Int {
        let before = strokes.count
        removeStrokes { $0.distance(to: point) <= radius }
        return before - strokes.count
    }
}
