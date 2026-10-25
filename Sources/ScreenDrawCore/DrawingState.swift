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

/// Undoable edits. Phase 1 covers add + move; erase/clear wipe the stack.
public enum DrawingUndoCommand: Equatable {
    case add
    case move(index: Int, previous: Stroke)
}

extension Stroke: Equatable {
    public static func == (lhs: Stroke, rhs: Stroke) -> Bool {
        lhs.points == rhs.points
            && lhs.color.isEqual(rhs.color)
            && lhs.width == rhs.width
            && lhs.shape == rhs.shape
            && lhs.kind == rhs.kind
            && lhs.text == rhs.text
            && abs(lhs.createdAt.timeIntervalSince(rhs.createdAt)) < 0.001
    }
}

public struct DrawingState {
    public private(set) var strokes: [Stroke] = []
    public private(set) var undoStack: [DrawingUndoCommand] = []

    public init() {}

    public mutating func add(_ stroke: Stroke) {
        strokes.append(stroke)
        undoStack.append(.add)
    }

    public mutating func undo() {
        guard let command = undoStack.popLast() else { return }
        switch command {
        case .add:
            guard !strokes.isEmpty else { return }
            strokes.removeLast()
        case let .move(index, previous):
            guard strokes.indices.contains(index) else { return }
            strokes[index] = previous
        }
    }

    /// Records one move undo entry after a whole-drag gesture (not per sample).
    public mutating func commitMove(at index: Int, from previous: Stroke) {
        guard strokes.indices.contains(index) else { return }
        let current = strokes[index]
        guard current != previous else { return }
        undoStack.append(.move(index: index, previous: previous))
    }

    public mutating func clear() {
        strokes.removeAll()
        undoStack.removeAll()
    }

    public mutating func removeStrokes(where shouldRemove: (Stroke) -> Bool) {
        let before = strokes.count
        strokes.removeAll(where: shouldRemove)
        if strokes.count != before {
            // Indices in move commands may be invalid after removals.
            undoStack.removeAll()
        }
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
        let removed = before - strokes.count
        if removed > 0 {
            undoStack.removeAll()
        }
        return removed
    }
}
