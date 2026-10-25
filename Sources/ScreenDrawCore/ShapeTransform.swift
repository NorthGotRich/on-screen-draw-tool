import CoreGraphics
import Foundation

public extension RecognizedShape {
    /// Geometric centre used as the pivot for hold-to-adjust scaling and rotation.
    var pivot: CGPoint {
        switch self {
        case let .line(from, to), let .arrow(from, to):
            return CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        case let .rectangle(rect):
            return CGPoint(x: rect.midX, y: rect.midY)
        case let .ellipse(center, _, _):
            return center
        case let .polygon(corners), let .polyline(corners):
            return Self.centroid(of: corners)
        }
    }

    /// Uniform scale and rotation about `pivot`. Rectangles that leave the axes become polygons.
    func transformed(scale: CGFloat, around pivot: CGPoint, rotation: CGFloat) -> RecognizedShape {
        let scale = max(0.25, min(8, scale))
        func map(_ point: CGPoint) -> CGPoint {
            Self.transform(point, scale: scale, around: pivot, rotation: rotation)
        }

        switch self {
        case let .line(from, to):
            return .line(from: map(from), to: map(to))
        case let .arrow(from, to):
            return .arrow(from: map(from), to: map(to))
        case let .rectangle(rect):
            let corners = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ].map(map)
            if abs(rotation) < 0.001 {
                return .rectangle(Self.boundingBox(of: corners))
            }
            return .polygon(corners)
        case let .ellipse(center, radii, angle):
            return .ellipse(
                center: map(center),
                radii: CGSize(width: radii.width * scale, height: radii.height * scale),
                rotation: angle + rotation
            )
        case let .polygon(corners):
            return .polygon(corners.map(map))
        case let .polyline(corners):
            return .polyline(corners.map(map))
        }
    }

    /// Translate the whole shape by `delta` without scaling or rotating.
    func translated(by delta: CGPoint) -> RecognizedShape {
        guard delta.x != 0 || delta.y != 0 else { return self }
        func move(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x + delta.x, y: point.y + delta.y)
        }

        switch self {
        case let .line(from, to):
            return .line(from: move(from), to: move(to))
        case let .arrow(from, to):
            return .arrow(from: move(from), to: move(to))
        case let .rectangle(rect):
            return .rectangle(rect.offsetBy(dx: delta.x, dy: delta.y))
        case let .ellipse(center, radii, rotation):
            return .ellipse(center: move(center), radii: radii, rotation: rotation)
        case let .polygon(corners):
            return .polygon(corners.map(move))
        case let .polyline(corners):
            return .polyline(corners.map(move))
        }
    }

    /// Open endpoints eligible for light diagram snapping.
    var snapEndpoints: [CGPoint] {
        switch self {
        case let .line(from, to), let .arrow(from, to):
            return [from, to]
        case let .polyline(corners):
            guard let first = corners.first, let last = corners.last, corners.count >= 2 else { return [] }
            return [first, last]
        default:
            return []
        }
    }

    /// Replace open endpoints that fall within `threshold` of an anchor.
    func snappingEndpoints(to anchors: [CGPoint], threshold: CGFloat) -> RecognizedShape {
        guard !anchors.isEmpty, threshold > 0 else { return self }

        func nearest(_ point: CGPoint) -> CGPoint {
            var best = point
            var bestDistance = threshold
            for anchor in anchors {
                let d = hypot(point.x - anchor.x, point.y - anchor.y)
                if d <= bestDistance {
                    bestDistance = d
                    best = anchor
                }
            }
            return best
        }

        switch self {
        case let .line(from, to):
            return .line(from: nearest(from), to: nearest(to))
        case let .arrow(from, to):
            return .arrow(from: nearest(from), to: nearest(to))
        case var .polyline(corners):
            guard corners.count >= 2 else { return self }
            corners[0] = nearest(corners[0])
            corners[corners.count - 1] = nearest(corners[corners.count - 1])
            return .polyline(corners)
        default:
            return self
        }
    }

    static func axisAlignedEllipse(in rect: CGRect) -> RecognizedShape {
        .ellipse(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radii: CGSize(width: rect.width / 2, height: rect.height / 2),
            rotation: 0
        )
    }

    static func transform(
        _ point: CGPoint,
        scale: CGFloat,
        around pivot: CGPoint,
        rotation: CGFloat
    ) -> CGPoint {
        let dx = point.x - pivot.x
        let dy = point.y - pivot.y
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        let rx = dx * cosR - dy * sinR
        let ry = dx * sinR + dy * cosR
        return CGPoint(x: pivot.x + rx * scale, y: pivot.y + ry * scale)
    }

    static func centroid(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let count = CGFloat(points.count)
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

public enum EndpointSnap {
    public static let defaultThreshold: CGFloat = 14

    /// Anchor points from existing strokes that a new open shape may snap to.
    public static func anchors(in strokes: [Stroke]) -> [CGPoint] {
        var points: [CGPoint] = []
        for stroke in strokes {
            guard let shape = stroke.shape else {
                if let first = stroke.points.first { points.append(first) }
                if let last = stroke.points.last, stroke.points.count > 1 { points.append(last) }
                continue
            }
            switch shape {
            case let .line(from, to), let .arrow(from, to):
                points.append(from)
                points.append(to)
            case let .rectangle(rect):
                points.append(contentsOf: [
                    CGPoint(x: rect.minX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.minY),
                    CGPoint(x: rect.maxX, y: rect.maxY),
                    CGPoint(x: rect.minX, y: rect.maxY)
                ])
            case let .polygon(corners), let .polyline(corners):
                points.append(contentsOf: corners)
            case .ellipse:
                break
            }
        }
        return points
    }

    public static func snap(
        _ shape: RecognizedShape,
        onto strokes: [Stroke],
        threshold: CGFloat = defaultThreshold
    ) -> RecognizedShape {
        shape.snappingEndpoints(to: anchors(in: strokes), threshold: threshold)
    }
}

/// Tracks whether a stroke is still freehand or is being adjusted as a recognized shape.
public enum StrokeSnapPhase: Equatable {
    case drawing
    case adjusting
}

public enum StrokeCommitPolicy {
    public static func shouldCommitShape(phase: StrokeSnapPhase) -> Bool {
        phase == .adjusting
    }
}

/// Determines whether a failed hold-to-snap gesture should provide feedback.
public enum FailedHoldFeedback {
    public static func shouldCue(snapEnabled: Bool, isInkTool: Bool, recognized: Bool) -> Bool {
        snapEnabled && isInkTool && !recognized
    }
}

/// Result of interpreting a right-click gesture.
public enum RightClickUndoAction: Equatable {
    case cancelInProgress
    case undoLast
    case ignore
}

public enum RightClickUndoPolicy {
    public static let debounceInterval: TimeInterval = 0.25
    public static let maxClickTravel: CGFloat = 6

    public static func action(
        hasInProgress: Bool,
        timeSinceLastAction: TimeInterval?,
        clickCount: Int,
        travel: CGFloat
    ) -> RightClickUndoAction {
        if let elapsed = timeSinceLastAction, elapsed < debounceInterval {
            return .ignore
        }
        // Only the first click of a multi-click counts as one undo.
        if clickCount != 1 {
            return .ignore
        }
        if travel > maxClickTravel {
            return .ignore
        }
        return hasInProgress ? .cancelInProgress : .undoLast
    }
}

/// Geometry used while moving, scaling, and rotating a recognized shape.
public enum ShapeAdjustMath {
    public static let minStartDistance: CGFloat = 24
    public static let moveZoneFraction: CGFloat = 0.20
    public static let moveZoneMin: CGFloat = 16
    /// Ignore rotation until the pointer twists past this (radians).
    public static let rotationDeadZone: CGFloat = 12 * .pi / 180
    public static let rotationDamping: CGFloat = 0.35
    /// After damping, snap tiny leftovers to axis-aligned.
    public static let axisSnapRadians: CGFloat = 6 * .pi / 180
    /// Cap how much scale may change in one sample (stops pivot-crossing spikes).
    public static let maxScaleStep: CGFloat = 0.35

    public static func startDistance(fromPointerToPivot distance: CGFloat) -> CGFloat {
        max(minStartDistance, distance)
    }

    public static func moveZoneRadius(startDistance: CGFloat) -> CGFloat {
        max(moveZoneMin, startDistance * moveZoneFraction)
    }

    public static func dampedRotation(_ delta: CGFloat) -> CGFloat {
        let magnitude = abs(delta)
        guard magnitude > rotationDeadZone else { return 0 }
        let excess = magnitude - rotationDeadZone
        let signed = delta >= 0 ? excess : -excess
        let damped = signed * rotationDamping
        return abs(damped) < axisSnapRadians ? 0 : damped
    }

    public static func clampedScale(
        distance: CGFloat,
        startDistance: CGFloat,
        previousScale: CGFloat
    ) -> CGFloat {
        let raw = max(0.25, min(8, distance / max(1, startDistance)))
        let delta = raw - previousScale
        if abs(delta) > maxScaleStep {
            return previousScale + (delta > 0 ? maxScaleStep : -maxScaleStep)
        }
        return raw
    }
}
