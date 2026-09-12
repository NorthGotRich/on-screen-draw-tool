import AppKit

public enum StrokeKind: Equatable {
    case pen
    case highlighter
    case text
}

public struct Stroke {
    public let points: [CGPoint]
    public let color: NSColor
    public let width: CGFloat
    /// When set, the stroke renders as this clean shape instead of the raw points.
    public let shape: RecognizedShape?
    public let kind: StrokeKind
    public let text: String?
    public let createdAt: Date

    public init(
        points: [CGPoint],
        color: NSColor,
        width: CGFloat,
        shape: RecognizedShape? = nil,
        kind: StrokeKind = .pen,
        text: String? = nil,
        createdAt: Date = Date()
    ) {
        self.points = points
        self.color = color
        self.width = width
        self.shape = shape
        self.kind = kind
        self.text = text
        self.createdAt = createdAt
    }

    public var fontSize: CGFloat {
        max(14, width * 2.6)
    }

    public var textFrame: CGRect {
        guard kind == .text, let text, let origin = points.first else { return .null }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGRect(x: origin.x, y: origin.y, width: max(8, size.width), height: max(8, size.height))
    }
}

public struct DrawingState {
    public private(set) var strokes: [Stroke] = []

    public init() {}

    public mutating func add(_ stroke: Stroke) {
        strokes.append(stroke)
    }

    public mutating func undo() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
    }

    public mutating func clear() {
        strokes.removeAll()
    }

    public mutating func removeStrokes(where shouldRemove: (Stroke) -> Bool) {
        strokes.removeAll(where: shouldRemove)
    }

    /// Topmost stroke under `point`, or nil if nothing is within pick range.
    public func hitIndex(at point: CGPoint, radius: CGFloat? = nil) -> Int? {
        for index in strokes.indices.reversed() {
            let stroke = strokes[index]
            let pick = radius ?? stroke.pickRadius
            if stroke.distance(to: point) <= pick {
                return index
            }
        }
        return nil
    }

    /// Translate the stroke at `index` by `delta`. Returns false if the index is invalid.
    @discardableResult
    public mutating func moveStroke(at index: Int, by delta: CGPoint) -> Bool {
        guard strokes.indices.contains(index) else { return false }
        guard delta.x != 0 || delta.y != 0 else { return true }
        strokes[index] = strokes[index].translated(by: delta)
        return true
    }

    /// Drops annotations older than `duration`. Returns how many were removed.
    @discardableResult
    public mutating func removeExpired(olderThan duration: TimeInterval, now: Date = Date()) -> Int {
        let before = strokes.count
        strokes.removeAll { now.timeIntervalSince($0.createdAt) >= duration }
        return before - strokes.count
    }
}
