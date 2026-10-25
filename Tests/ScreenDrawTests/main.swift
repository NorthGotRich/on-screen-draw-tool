import AppKit
import ScreenDrawCore

// MARK: - Test harness

var failures: [String] = []

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        failures.append(message)
    }
}

/// Deterministic jitter so recognizer results are reproducible across runs.
struct Jitter {
    private var seed: UInt64

    init(seed: UInt64 = 0x5EED) {
        self.seed = seed
    }

    mutating func next(_ magnitude: CGFloat) -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let unit = CGFloat((seed >> 33) % 2001) / 1000 - 1
        return unit * magnitude
    }
}

// MARK: - DrawingState

func testDrawingState() {
    func stroke(width: CGFloat) -> Stroke {
        Stroke(
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10)],
            color: .systemRed,
            width: width
        )
    }

    var state = DrawingState()
    state.add(stroke(width: 3))
    state.add(stroke(width: 10))
    expect(state.strokes.count == 2, "expected two strokes")

    state.undo()
    expect(state.strokes.count == 1, "undo should leave one stroke")
    expect(state.strokes[0].width == 3, "undo should remove the most recent stroke")

    state.clear()
    expect(state.strokes.isEmpty, "clear should remove all strokes")

    state.undo()
    expect(state.strokes.isEmpty, "undo on an empty canvas should be safe")

    let shaped = Stroke(
        points: [.zero],
        color: .systemBlue,
        width: 6,
        shape: .rectangle(CGRect(x: 0, y: 0, width: 10, height: 10))
    )
    expect(shaped.shape != nil, "a stroke should be able to carry a recognized shape")
    expect(stroke(width: 3).shape == nil, "freehand strokes should default to no shape")

    let tap = Stroke(points: [CGPoint(x: 40, y: 40)], color: .systemRed, width: 8)
    state.add(tap)
    expect(state.strokes.count == 1, "a single-point click should become a stroke")
    expect(tap.distance(to: CGPoint(x: 40, y: 40)) < 1, "a click-dot should be hittable at its centre")
    expect(tap.distance(to: CGPoint(x: 80, y: 80)) > 20, "a click-dot should not hit far away")
}

// MARK: - Shape recognition

func testBrandAssetFilesExist() {
    let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let root = testsDir.deletingLastPathComponent().deletingLastPathComponent()
    let names = ["icon-1024.png", "icon-1024-light.png", "MenuBarPencil.png", "ToolbarPencil.png", "Wordmark.png"]
    for name in names {
        let url = root.appendingPathComponent("Resources").appendingPathComponent(name)
        expect(FileManager.default.fileExists(atPath: url.path), "missing brand asset Resources/\(name)")
    }
}

func testStraightLineSnapsToHorizontal() {
    var jitter = Jitter()
    let points = (0...40).map { step -> CGPoint in
        let t = CGFloat(step) / 40
        return CGPoint(x: 100 + t * 300, y: 200 + jitter.next(2))
    }

    guard case let .line(from, to)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a nearly horizontal stroke should be recognized as a line")
        return
    }
    expect(from.y == to.y, "a near-horizontal line should snap flat")
    expect(abs(from.x - 100) < 5 && abs(to.x - 400) < 5, "line should keep its endpoints")
}

func testDiagonalLineKeepsItsAngle() {
    var jitter = Jitter(seed: 99)
    let points = (0...40).map { step -> CGPoint in
        let t = CGFloat(step) / 40
        return CGPoint(x: 50 + t * 200, y: 50 + t * 200 + jitter.next(1.5))
    }

    guard case let .line(from, to)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a diagonal stroke should be recognized as a line")
        return
    }
    expect(from.y != to.y, "a 45 degree line should not be flattened")
}

func testCircleBecomesEllipse() {
    var jitter = Jitter(seed: 7)
    let points = (0..<72).map { step -> CGPoint in
        let angle = CGFloat(step) / 72 * 2 * .pi
        let radius = 120 + jitter.next(4)
        return CGPoint(x: 300 + cos(angle) * radius, y: 300 + sin(angle) * radius)
    }

    guard case let .ellipse(center, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a circular stroke should be recognized as an ellipse")
        return
    }
    expect(abs(radii.width - radii.height) < 15, "a circle should stay roughly square in its bounds")
    expect(abs(center.x - 300) < 12 && abs(center.y - 300) < 12, "ellipse should be centred on the stroke")
}

func testRectangleSnapsToBoundingBox() {
    var jitter = Jitter(seed: 31)
    let corners = [
        CGPoint(x: 100, y: 100),
        CGPoint(x: 400, y: 100),
        CGPoint(x: 400, y: 280),
        CGPoint(x: 100, y: 280)
    ]

    var points: [CGPoint] = []
    for index in 0..<corners.count {
        let start = corners[index]
        let end = corners[(index + 1) % corners.count]
        for step in 0..<25 {
            let t = CGFloat(step) / 25
            points.append(
                CGPoint(
                    x: start.x + (end.x - start.x) * t + jitter.next(2.5),
                    y: start.y + (end.y - start.y) * t + jitter.next(2.5)
                )
            )
        }
    }

    guard case let .rectangle(rect)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a rectangular stroke should be recognized as a rectangle")
        return
    }
    expect(abs(rect.width - 300) < 15, "rectangle width should match the drawn box")
    expect(abs(rect.height - 180) < 15, "rectangle height should match the drawn box")
}

func testTriangleBecomesPolygon() {
    var jitter = Jitter(seed: 4242)
    let corners = [
        CGPoint(x: 200, y: 100),
        CGPoint(x: 340, y: 320),
        CGPoint(x: 60, y: 320)
    ]

    var points: [CGPoint] = []
    for index in 0..<corners.count {
        let start = corners[index]
        let end = corners[(index + 1) % corners.count]
        for step in 0..<30 {
            let t = CGFloat(step) / 30
            points.append(
                CGPoint(
                    x: start.x + (end.x - start.x) * t + jitter.next(2),
                    y: start.y + (end.y - start.y) * t + jitter.next(2)
                )
            )
        }
    }

    guard case let .polygon(vertices)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a triangular stroke should be recognized as a polygon")
        return
    }
    expect(vertices.count == 3, "a triangle should resolve to three corners, got \(vertices.count)")
}

func testScribbleIsNotRecognized() {
    var jitter = Jitter(seed: 2024)
    let points = (0..<80).map { step -> CGPoint in
        let t = CGFloat(step)
        return CGPoint(
            x: 200 + sin(t * 0.9) * 90 + jitter.next(18),
            y: 200 + cos(t * 0.4) * 40 + jitter.next(18)
        )
    }

    let found = ShapeRecognizer.default.recognize(points)
    expect(
        found == nil,
        "a messy scribble should not be snapped to a shape, got \(String(describing: found))"
    )
}

func testTooSmallOrTooShortInputIsIgnored() {
    expect(ShapeRecognizer.default.recognize([]) == nil, "empty input should be ignored")

    let threePoints = [CGPoint(x: 0, y: 0), CGPoint(x: 5, y: 0), CGPoint(x: 10, y: 0)]
    expect(ShapeRecognizer.default.recognize(threePoints) == nil, "very short strokes should be ignored")

    let tiny = (0..<20).map { CGPoint(x: CGFloat($0) * 0.2, y: 0) }
    expect(ShapeRecognizer.default.recognize(tiny) == nil, "tiny strokes should be ignored")
}

// MARK: - Refined circle and line accuracy

/// The fit must recover the true circle, not the bounding box, even with an outlier wobble.
func testCircleFitResistsAnOutlierWobble() {
    var jitter = Jitter(seed: 611)
    var points = (0..<72).map { step -> CGPoint in
        let angle = CGFloat(step) / 72 * 2 * .pi
        let radius = 100 + jitter.next(3)
        return CGPoint(x: 400 + cos(angle) * radius, y: 300 + sin(angle) * radius)
    }
    // A single overshoot would stretch a bounding-box fit but barely move a least-squares fit.
    points[18] = CGPoint(x: 400, y: 300 + 128)

    guard case let .ellipse(center, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a wobbly circle should still be recognized")
        return
    }
    expect(abs(radii.width - 100) < 8, "radius should stay near 100, got \(radii.width)")
    expect(abs(radii.width - radii.height) < 1, "a circle should snap to equal axes")
    expect(
        abs(center.x - 400) < 6 && abs(center.y - 300) < 6,
        "centre should stay near (400,300), got (\(center.x),\(center.y))"
    )
}

func testOvalStaysAnOval() {
    var jitter = Jitter(seed: 812)
    let points = (0..<80).map { step -> CGPoint in
        let angle = CGFloat(step) / 80 * 2 * .pi
        return CGPoint(
            x: 300 + cos(angle) * 160 + jitter.next(3),
            y: 250 + sin(angle) * 70 + jitter.next(3)
        )
    }

    guard case let .ellipse(_, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("an oval stroke should be recognized as an ellipse")
        return
    }
    expect(abs(radii.width - 160) < 14, "oval width should be preserved, got \(radii.width)")
    expect(abs(radii.height - 70) < 14, "oval height should be preserved, got \(radii.height)")
    expect(radii.width > radii.height * 1.5, "an oval should not be forced into a circle")
}

/// A square must not be mistaken for a circle now that both are scored together.
func testSquareIsNotMistakenForACircle() {
    var jitter = Jitter(seed: 5150)
    let corners = [
        CGPoint(x: 100, y: 100),
        CGPoint(x: 300, y: 100),
        CGPoint(x: 300, y: 300),
        CGPoint(x: 100, y: 300)
    ]

    var points: [CGPoint] = []
    for index in 0..<corners.count {
        let start = corners[index]
        let end = corners[(index + 1) % corners.count]
        for step in 0..<25 {
            let t = CGFloat(step) / 25
            points.append(
                CGPoint(
                    x: start.x + (end.x - start.x) * t + jitter.next(2),
                    y: start.y + (end.y - start.y) * t + jitter.next(2)
                )
            )
        }
    }

    switch ShapeRecognizer.default.recognize(points) {
    case .rectangle:
        return
    case let .polygon(found) where found.count == 4:
        return
    case let other:
        failures.append("a square should be a rectangle or 4-gon, got \(String(describing: other))")
    }
}

/// Shaky boxy loop must never fall through to a circle.
func testShakySquareNeverBecomesACircle() {
    let corners = [
        CGPoint(x: 120, y: 110),
        CGPoint(x: 310, y: 105),
        CGPoint(x: 305, y: 295),
        CGPoint(x: 115, y: 300),
        CGPoint(x: 120, y: 110)
    ]
    let result = ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 5))
    switch result {
    case .rectangle:
        break
    case let .polygon(found) where found.count == 4:
        let angles = (0..<4).map { index -> CGFloat in
            let previous = found[(index + 3) % 4]
            let current = found[index]
            let next = found[(index + 1) % 4]
            let a = atan2(previous.y - current.y, previous.x - current.x)
            let b = atan2(next.y - current.y, next.x - current.x)
            var degrees = abs(a - b) * 180 / .pi
            if degrees > 180 { degrees = 360 - degrees }
            return degrees
        }
        expect(angles.allSatisfy { abs($0 - 90) < 20 }, "4-gon corners should be ~90°")
    case let .ellipse(_, radii, _) where abs(radii.width - radii.height) < 1:
        expect(false, "a shaky square must never snap to a circle")
    case let other:
        expect(false, "a shaky square should be a rectangle/4-gon, got \(String(describing: other))")
    }
}

/// Slightly elongated freehand circle must still snap to equal radii, not an oval.
func testSlightlyWobblyCircleIsNotAnOval() {
    var jitter = Jitter(seed: 0xC1C2)
    let points = (0...80).map { step -> CGPoint in
        let angle = CGFloat(step) / 80 * 2 * .pi
        // Mild stretch (~1.08) plus wobble — should still collapse to a circle.
        let rx = 110 + jitter.next(3)
        let ry = 102 + jitter.next(3)
        return CGPoint(
            x: 280 + cos(angle) * rx,
            y: 260 + sin(angle) * ry
        )
    }

    guard case let .ellipse(_, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a near-round stroke should still be an ellipse/circle")
        return
    }
    let aspect = max(radii.width, radii.height) / max(0.001, min(radii.width, radii.height))
    expect(aspect < 1.05, "near-round should force equal radii, aspect \(aspect)")
}

/// Triangle with a large endpoint gap must close to a 3-gon, not an open polyline.
func testOpenTriangleClosesInsteadOfPolyline() {
    // Three sides; leave a gap of ~40% of the bbox diagonal between end and start.
    let a = CGPoint(x: 100, y: 100)
    let b = CGPoint(x: 340, y: 110)
    let c = CGPoint(x: 200, y: 320)
    let diagonal = hypot(CGFloat(240), CGFloat(220))
    let gap = 0.4 * diagonal
    let leg = hypot(a.x - c.x, a.y - c.y)
    let towardA = CGPoint(
        x: c.x + (a.x - c.x) * (1 - gap / leg),
        y: c.y + (a.y - c.y) * (1 - gap / leg)
    )
    // Draw A → B → C → short of A
    let corners = [a, b, c, towardA]
    let result = ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 3.5))
    switch result {
    case let .polygon(found):
        expect(found.count == 3, "open triangle should close to 3 corners, got \(found.count)")
    case .polyline, .line:
        expect(false, "open triangle must not stay a polyline/line")
    case let other:
        expect(false, "open triangle should be a polygon, got \(String(describing: other))")
    }
}

func testRightClickUndoCancelsInProgressWithoutUndo() {
    expect(
        RightClickUndoPolicy.action(
            hasInProgress: true,
            timeSinceLastAction: nil,
            clickCount: 1,
            travel: 0
        ) == .cancelInProgress,
        "mid-stroke right-click should cancel ink, not undo"
    )
    expect(
        RightClickUndoPolicy.action(
            hasInProgress: false,
            timeSinceLastAction: nil,
            clickCount: 1,
            travel: 0
        ) == .undoLast,
        "idle right-click should undo one stroke"
    )
    expect(
        RightClickUndoPolicy.action(
            hasInProgress: false,
            timeSinceLastAction: 0.1,
            clickCount: 1,
            travel: 0
        ) == .ignore,
        "debounced right-click should be ignored"
    )
    expect(
        RightClickUndoPolicy.action(
            hasInProgress: false,
            timeSinceLastAction: nil,
            clickCount: 2,
            travel: 0
        ) == .ignore,
        "double-click second count should not undo again"
    )
    expect(
        RightClickUndoPolicy.action(
            hasInProgress: false,
            timeSinceLastAction: nil,
            clickCount: 1,
            travel: 20
        ) == .ignore,
        "right-drag should not undo"
    )
}

func testShapeAdjustMathDampsSmallRotationAndClampsScale() {
    expect(
        ShapeAdjustMath.dampedRotation(5 * .pi / 180) == 0,
        "small twists inside the dead zone should not rotate"
    )
    let twisted = ShapeAdjustMath.dampedRotation(40 * .pi / 180)
    expect(twisted > 0, "a clear twist should produce some rotation")
    expect(twisted < 40 * .pi / 180, "rotation should be damped below the raw angle")

    expect(ShapeAdjustMath.startDistance(fromPointerToPivot: 5) == 24, "tiny start radius should floor at 24")
    expect(ShapeAdjustMath.moveZoneRadius(startDistance: 100) == 20, "move zone is 20% of start distance")

    let spiked = ShapeAdjustMath.clampedScale(distance: 400, startDistance: 24, previousScale: 1)
    expect(spiked <= 1 + ShapeAdjustMath.maxScaleStep + 0.001, "scale spikes should be stepped")
}

func testShapeTranslationPreservesGeometry() {
    let rect = RecognizedShape.rectangle(CGRect(x: 10, y: 20, width: 40, height: 30))
    guard case let .rectangle(moved) = rect.translated(by: CGPoint(x: 5, y: -3)) else {
        expect(false, "translated rectangle should stay a rectangle")
        return
    }
    expect(abs(moved.origin.x - 15) < 0.01 && abs(moved.origin.y - 17) < 0.01, "origin should move by delta")
    expect(abs(moved.width - 40) < 0.01 && abs(moved.height - 30) < 0.01, "size should be unchanged")

    let circle = RecognizedShape.ellipse(
        center: CGPoint(x: 50, y: 50),
        radii: CGSize(width: 20, height: 20),
        rotation: 0.2
    )
    guard case let .ellipse(center, radii, rotation) = circle.translated(by: CGPoint(x: 10, y: 0)) else {
        expect(false, "translated ellipse should stay an ellipse")
        return
    }
    expect(abs(center.x - 60) < 0.01 && abs(center.y - 50) < 0.01, "ellipse centre should move")
    expect(abs(radii.width - 20) < 0.01 && abs(rotation - 0.2) < 0.001, "radii and rotation stay put")
}

/// Triangle with deliberately rounded corners — generic segments often return nil (freehand).
func testRoundedCornerTriangleSnaps() {
    let a = CGPoint(x: 200, y: 80)
    let b = CGPoint(x: 380, y: 320)
    let c = CGPoint(x: 60, y: 300)
    var points: [CGPoint] = []
    var jitter = Jitter(seed: 0x71A1)
    let verts = [a, b, c, a]
    for index in 0..<3 {
        let start = verts[index]
        let end = verts[index + 1]
        for step in 0..<36 {
            let t = CGFloat(step) / 36
            // Soften corners with a quadratic blend near the ends.
            let soften = min(t, 1 - t)
            let bulge = soften < 0.18 ? (0.18 - soften) * 28 : 0
            let nx = -(end.y - start.y)
            let ny = end.x - start.x
            let nLen = max(1, hypot(nx, ny))
            points.append(
                CGPoint(
                    x: start.x + (end.x - start.x) * t + (nx / nLen) * bulge + jitter.next(2),
                    y: start.y + (end.y - start.y) * t + (ny / nLen) * bulge + jitter.next(2)
                )
            )
        }
    }

    switch ShapeRecognizer.default.recognize(points) {
    case let .polygon(found):
        expect(found.count == 3, "rounded-corner triangle should be a 3-gon, got \(found.count)")
    case let other:
        expect(false, "rounded-corner triangle must not stay freehand, got \(String(describing: other))")
    }
}

/// Scalene triangle with a large endpoint gap (~48% of diagonal) should still close.
func testNearlyOpenScaleneTriangleSnaps() {
    let a = CGPoint(x: 90, y: 110)
    let b = CGPoint(x: 360, y: 90)
    let c = CGPoint(x: 220, y: 340)
    let boxW = abs(b.x - a.x)
    let boxH = abs(c.y - a.y)
    let diagonal = hypot(boxW, boxH)
    let gap = 0.48 * diagonal
    let leg = hypot(a.x - c.x, a.y - c.y)
    let towardA = CGPoint(
        x: c.x + (a.x - c.x) * (1 - gap / leg),
        y: c.y + (a.y - c.y) * (1 - gap / leg)
    )

    switch ShapeRecognizer.default.recognize(strokePath(through: [a, b, c, towardA], wobble: 4)) {
    case let .polygon(found):
        expect(found.count == 3, "nearly-open scalene should close to 3 corners, got \(found.count)")
    case .polyline, .line, nil:
        expect(false, "nearly-open scalene must not stay freehand or open lines")
    case let other:
        expect(false, "nearly-open scalene should be a polygon, got \(String(describing: other))")
    }
}

func testStrokeTranslatedMovesFreehandAndShape() {
    let freehand = Stroke(
        points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 10)],
        color: .systemRed,
        width: 4
    )
    let movedFreehand = freehand.translated(by: CGPoint(x: 5, y: -3))
    expect(abs(movedFreehand.points[0].x - 15) < 0.01, "freehand points should move")
    expect(abs(movedFreehand.points[0].y - 7) < 0.01, "freehand points should move in y")

    let shaped = Stroke(
        points: [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0)],
        color: .systemBlue,
        width: 3,
        shape: .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 20, y: 0))
    )
    let movedShape = shaped.translated(by: CGPoint(x: 10, y: 4))
    guard case let .line(from, to)? = movedShape.shape else {
        expect(false, "shaped stroke should keep a line shape")
        return
    }
    expect(abs(from.x - 10) < 0.01 && abs(from.y - 4) < 0.01, "shape start should move")
    expect(abs(to.x - 30) < 0.01 && abs(to.y - 4) < 0.01, "shape end should move")
}

func testHitIndexPrefersTopmostStroke() {
    var state = DrawingState()
    let lower = Stroke(
        points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)],
        color: .systemRed,
        width: 4,
        shape: .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
    )
    let upper = Stroke(
        points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)],
        color: .systemBlue,
        width: 4,
        shape: .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 100, y: 0))
    )
    state.add(lower)
    state.add(upper)
    expect(state.hitIndex(at: CGPoint(x: 50, y: 0)) == 1, "topmost overlapping stroke should win")
    expect(state.moveStroke(at: 1, by: CGPoint(x: 0, y: 20)), "moveStroke should succeed")
    expect(state.hitIndex(at: CGPoint(x: 50, y: 0)) == 0, "after move, lower stroke remains at original line")
    expect(state.hitIndex(at: CGPoint(x: 50, y: 20)) == 1, "moved stroke should be hittable at new place")
}

/// A hook at the end of a stroke used to drag the endpoint chord off the true line.
func testLineIgnoresEndHook() {
    var jitter = Jitter(seed: 1234)
    var points = (0...50).map { step -> CGPoint in
        let t = CGFloat(step) / 50
        return CGPoint(x: 100 + t * 400, y: 300 + jitter.next(1.5))
    }
    // Small upward hook on the last few samples, as happens when lifting the mouse.
    for offset in 0..<4 {
        let index = points.count - 4 + offset
        points[index] = CGPoint(x: points[index].x, y: points[index].y + CGFloat(offset) * 4)
    }

    guard case let .line(from, to)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a line with a lift hook should still be recognized")
        return
    }
    expect(from.y == to.y, "the line should still snap flat despite the hook")
    expect(abs(from.y - 300) < 6, "the fitted line should sit near y=300, got \(from.y)")
}

func testLineEndpointsSpanTheStroke() {
    var jitter = Jitter(seed: 606)
    let points = (0...60).map { step -> CGPoint in
        let t = CGFloat(step) / 60
        return CGPoint(x: 120 + t * 360 + jitter.next(1), y: 500 - t * 360 + jitter.next(1))
    }

    guard case let .line(from, to)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a diagonal stroke should be recognized as a line")
        return
    }
    let length = hypot(to.x - from.x, to.y - from.y)
    let expected = hypot(CGFloat(360), CGFloat(360))
    expect(abs(length - expected) < 20, "line length should span the stroke, got \(length)")
    // Direction must follow the drawing order (left-to-right, downward on screen).
    expect(from.x < to.x, "the line should keep the drawing direction")
}

// MARK: - Eraser geometry

func testStrokeDistanceForFreehandAndShapes() {
    let freehand = Stroke(
        points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)],
        color: .systemRed,
        width: 4
    )
    expect(freehand.distance(to: CGPoint(x: 50, y: 10)) == 10, "distance to a horizontal stroke")
    expect(freehand.distance(to: CGPoint(x: 50, y: 0)) == 0, "a point on the stroke has zero distance")
    expect(freehand.distance(to: CGPoint(x: 200, y: 0)) == 100, "distance past the end is clamped")

    let line = Stroke(
        points: [],
        color: .systemRed,
        width: 4,
        shape: .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 0, y: 100))
    )
    expect(line.distance(to: CGPoint(x: 7, y: 50)) == 7, "distance to a snapped line")

    let rectangle = Stroke(
        points: [],
        color: .systemRed,
        width: 4,
        shape: .rectangle(CGRect(x: 0, y: 0, width: 100, height: 100))
    )
    // The interior is far from the outline, which is what an outline eraser should report.
    expect(rectangle.distance(to: CGPoint(x: 50, y: 50)) == 50, "distance from a rectangle's centre")
    expect(rectangle.distance(to: CGPoint(x: 50, y: 0)) == 0, "a point on the rectangle edge")

    let circle = Stroke(
        points: [],
        color: .systemRed,
        width: 4,
        shape: .ellipse(center: CGPoint(x: 50, y: 50), radii: CGSize(width: 50, height: 50), rotation: 0)
    )
    let onRim = circle.distance(to: CGPoint(x: 100, y: 50))
    expect(onRim < 1, "a point on the circle rim should be within sampling error, got \(onRim)")
}

func testEraserRemovesOnlyNearbyStrokes() {
    var state = DrawingState()
    state.add(Stroke(points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], color: .systemRed, width: 4))
    state.add(Stroke(points: [CGPoint(x: 0, y: 500), CGPoint(x: 100, y: 500)], color: .systemBlue, width: 4))

    let removed = state.eraseStrokes(near: CGPoint(x: 50, y: 10), radius: 22)
    expect(removed == 1, "the eraser should remove exactly the stroke under it, removed \(removed)")
    expect(state.strokes.count == 1, "the far stroke should survive")

    let none = state.eraseStrokes(near: CGPoint(x: 2000, y: 2000), radius: 22)
    expect(none == 0, "erasing empty space should remove nothing")
    expect(state.strokes.count == 1, "erasing empty space should leave the canvas untouched")
}

// MARK: - Open multi-segment straightening

/// Samples a run of corner points into a dense, slightly wobbly stroke.
func strokePath(through corners: [CGPoint], perSegment: Int = 30, wobble: CGFloat = 1.5) -> [CGPoint] {
    var jitter = Jitter(seed: 0xB2ACE)
    var points: [CGPoint] = []
    for index in 0..<(corners.count - 1) {
        let start = corners[index]
        let end = corners[index + 1]
        for step in 0...perSegment {
            let t = CGFloat(step) / CGFloat(perSegment)
            points.append(
                CGPoint(
                    x: start.x + (end.x - start.x) * t + jitter.next(wobble),
                    y: start.y + (end.y - start.y) * t + jitter.next(wobble)
                )
            )
        }
    }
    return points
}

func testBracketStraightensIntoRightAngles() {
    // A hand-drawn "[" with drifting, non-square corners.
    let drawn = [
        CGPoint(x: 180, y: 100),
        CGPoint(x: 104, y: 106),
        CGPoint(x: 96, y: 300),
        CGPoint(x: 176, y: 308)
    ]

    guard case let .polyline(corners)? = ShapeRecognizer.default.recognize(strokePath(through: drawn)) else {
        expect(false, "a bracket should straighten into an open polyline")
        return
    }

    expect(corners.count == 4, "a bracket should keep four corners, got \(corners.count)")
    guard corners.count == 4 else { return }

    // The near-horizontal top and bottom should flatten, and the spine should go vertical.
    expect(abs(corners[0].y - corners[1].y) < 0.001, "the top segment should be exactly horizontal")
    expect(abs(corners[1].x - corners[2].x) < 0.001, "the spine should be exactly vertical")
    expect(abs(corners[2].y - corners[3].y) < 0.001, "the bottom segment should be exactly horizontal")
    expect(corners[3].x > corners[2].x, "the bottom arm should still point right")
}

func testCornerStraightensIntoTwoSegments() {
    let drawn = [CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 260), CGPoint(x: 280, y: 264)]

    guard case let .polyline(corners)? = ShapeRecognizer.default.recognize(strokePath(through: drawn)) else {
        expect(false, "an L should straighten into an open polyline")
        return
    }
    expect(corners.count == 3, "an L should have three corners, got \(corners.count)")
}

func testGentleArcDoesNotStraighten() {
    // A smooth 120° arc must stay freehand rather than becoming a chain of segments.
    let points = (0...60).map { step -> CGPoint in
        let angle = CGFloat(step) / 60 * (2 * .pi / 3)
        return CGPoint(x: 200 + cos(angle) * 150, y: 200 + sin(angle) * 150)
    }

    if case .polyline = ShapeRecognizer.default.recognize(points) {
        expect(false, "a smooth arc should not be straightened into segments")
    }
}

func testNearlyStraightStrokeStaysALine() {
    let points = strokePath(through: [CGPoint(x: 60, y: 200), CGPoint(x: 400, y: 206)], perSegment: 60)
    if case .line = ShapeRecognizer.default.recognize(points) {
        return
    }
    expect(false, "a nearly straight stroke should stay a single line, not split at a corner")
}

// MARK: - Circle accuracy

func testNearlyClosedCircleStillSnaps() {
    // 320° of a circle: closes visually but leaves a real endpoint gap.
    var jitter = Jitter(seed: 0xC1C1E)
    let points = (0...80).map { step -> CGPoint in
        let angle = CGFloat(step) / 80 * (2 * .pi * 320 / 360)
        return CGPoint(
            x: 300 + cos(angle) * 120 + jitter.next(2),
            y: 300 + sin(angle) * 120 + jitter.next(2)
        )
    }

    guard case let .ellipse(center, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a 320° loop should still snap to a circle")
        return
    }
    expect(abs(radii.width - radii.height) < 3, "it should snap round, got \(radii)")
    expect(abs(radii.width * 2 - 240) < 20, "the diameter should be near 240, got \(radii.width * 2)")
    expect(abs(center.x - 300) < 8 && abs(center.y - 300) < 8, "the centre should be near (300, 300)")
}

func testHalfCircleIsNotSnappedToACircle() {
    let points = (0...50).map { step -> CGPoint in
        let angle = CGFloat(step) / 50 * .pi
        return CGPoint(x: 300 + cos(angle) * 120, y: 300 + sin(angle) * 120)
    }

    if case .ellipse = ShapeRecognizer.default.recognize(points) {
        expect(false, "a half circle should not be completed into a full circle")
    }
}

func testCircleFitRecoversCenterAndRadius() {
    var jitter = Jitter(seed: 0xF17)
    let points = (0...90).map { step -> CGPoint in
        let angle = CGFloat(step) / 90 * 2 * .pi
        return CGPoint(
            x: 412 + cos(angle) * 87 + jitter.next(2.5),
            y: 268 + sin(angle) * 87 + jitter.next(2.5)
        )
    }

    guard case let .ellipse(center, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a hand-drawn circle should be recognized")
        return
    }
    expect(abs(center.x - 412) < 4, "centre x should be near 412, got \(center.x)")
    expect(abs(center.y - 268) < 4, "centre y should be near 268, got \(center.y)")
    expect(abs(radii.width - 87) < 4, "radius should be near 87, got \(radii.width)")
}

func testRotatedSquareBecomesAClosedPolygon() {
    let corners = [
        CGPoint(x: 200, y: 100),
        CGPoint(x: 300, y: 200),
        CGPoint(x: 200, y: 300),
        CGPoint(x: 100, y: 200),
        CGPoint(x: 200, y: 100)
    ]

    switch ShapeRecognizer.default.recognize(strokePath(through: corners)) {
    case let .polygon(found):
        expect(found.count == 4, "a rotated square should close into four corners, got \(found.count)")
    default:
        expect(false, "a closed rotated square should snap to a polygon")
    }
}

func testEraserHitsASnappedPolyline() {
    let corners = [CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 300), CGPoint(x: 260, y: 300)]
    let stroke = Stroke(points: corners, color: .systemRed, width: 4, shape: .polyline(corners))

    // On the open path, and on the side that a closed shape would have filled in.
    expect(stroke.distance(to: CGPoint(x: 180, y: 302)) < 4, "a point on the bottom arm should be close")
    expect(stroke.distance(to: CGPoint(x: 102, y: 200)) < 4, "a point on the spine should be close")
    // Sits on the edge a closed shape would have added between the two free ends.
    expect(
        stroke.distance(to: CGPoint(x: 180, y: 200)) > 50,
        "a polyline should not be treated as closed"
    )
}

// MARK: - Sensitivity to imprecise input

/// Samples a closed regular polygon with the given number of sides.
func regularPolygon(sides: Int, radius: CGFloat, center: CGPoint = CGPoint(x: 300, y: 300)) -> [CGPoint] {
    var corners = (0..<sides).map { index -> CGPoint in
        let angle = CGFloat(index) / CGFloat(sides) * 2 * .pi
        return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }
    corners.append(corners[0])
    return corners
}

func testSloppyCircleStillSnaps() {
    // Heavy wobble and only 285° of coverage: the kind of loop drawn in a hurry.
    var jitter = Jitter(seed: 0x51099)
    let points = (0...70).map { step -> CGPoint in
        let angle = CGFloat(step) / 70 * (2 * .pi * 285 / 360)
        return CGPoint(
            x: 300 + cos(angle) * 95 + jitter.next(6),
            y: 300 + sin(angle) * 95 + jitter.next(6)
        )
    }

    guard case let .ellipse(_, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a hurried, unclosed circle should still snap")
        return
    }
    expect(abs(radii.width - radii.height) < 6, "it should come out round, got \(radii)")
}

func testSloppyOvalStillSnaps() {
    var jitter = Jitter(seed: 0x0FA1)
    let points = (0...70).map { step -> CGPoint in
        let angle = CGFloat(step) / 70 * (2 * .pi * 330 / 360)
        return CGPoint(
            x: 300 + cos(angle) * 150 + jitter.next(6),
            y: 300 + sin(angle) * 80 + jitter.next(6)
        )
    }

    guard case let .ellipse(_, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a wobbly oval should snap")
        return
    }
    expect(radii.width > radii.height * 1.4, "it should stay oval, got \(radii)")
}

func testSloppyTriangleSnaps() {
    let corners = [
        CGPoint(x: 200, y: 100),
        CGPoint(x: 330, y: 300),
        CGPoint(x: 80, y: 300),
        CGPoint(x: 200, y: 100)
    ]

    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 3.5)) {
    case let .polygon(found):
        expect(found.count == 3, "a wobbly triangle should keep three corners, got \(found.count)")
    case let other:
        expect(false, "a wobbly triangle should snap to a polygon, got \(String(describing: other))")
    }
}

func testPentagonAndHexagonSnap() {
    for sides in [5, 6] {
        let points = strokePath(through: regularPolygon(sides: sides, radius: 130), wobble: 2.5)
        switch ShapeRecognizer.default.recognize(points) {
        case let .polygon(found):
            expect(found.count == sides, "a \(sides)-gon should keep \(sides) corners, got \(found.count)")
        case let other:
            expect(false, "a \(sides)-gon should snap to a polygon, got \(String(describing: other))")
        }
    }
}

func testZigZagSnapsToAMultiPointLine() {
    let corners = [
        CGPoint(x: 100, y: 300),
        CGPoint(x: 160, y: 180),
        CGPoint(x: 220, y: 300),
        CGPoint(x: 280, y: 180),
        CGPoint(x: 340, y: 300)
    ]

    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 2)) {
    case let .polyline(found):
        expect(found.count == 5, "a zig-zag should keep five points, got \(found.count)")
    case let other:
        expect(false, "a zig-zag should snap to a multi-point line, got \(String(describing: other))")
    }
}

func testShallowBendIsKeptAsTwoSegments() {
    // A wide, shallow "V" — a bend of roughly 19°, easy to mistake for one straight line.
    let corners = [CGPoint(x: 100, y: 300), CGPoint(x: 250, y: 275), CGPoint(x: 400, y: 300)]

    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 1.5)) {
    case let .polyline(found):
        expect(found.count == 3, "a shallow bend should keep three points, got \(found.count)")
    case let other:
        expect(false, "a shallow bend should not be flattened into one line, got \(String(describing: other))")
    }
}

// MARK: - Guards against over-eager snapping

func testWavyLineIsNotStraightened() {
    // A deliberate wave: curved everywhere, so it must stay freehand.
    let points = (0...90).map { step -> CGPoint in
        let t = CGFloat(step) / 90
        return CGPoint(x: 100 + t * 320, y: 250 + sin(t * 2.5 * .pi) * 45)
    }

    let found = ShapeRecognizer.default.recognize(points)
    switch found {
    case .polyline, .line:
        expect(false, "a wavy line should not be straightened, got \(String(describing: found))")
    default:
        break
    }
}

func testSpiralIsNotSnappedToACircle() {
    // Two turns with a growing radius: covers a full turn, but is not a circle.
    let points = (0...120).map { step -> CGPoint in
        let t = CGFloat(step) / 120
        let angle = t * 4 * .pi
        let radius = 40 + t * 90
        return CGPoint(x: 300 + cos(angle) * radius, y: 300 + sin(angle) * radius)
    }

    let found = ShapeRecognizer.default.recognize(points)
    expect(found == nil, "a spiral should not be snapped, got \(String(describing: found))")
}

func testFreehandArrowheadSnapsToArrow() {
    var points: [CGPoint] = (0...40).map { step in
        let t = CGFloat(step) / 40
        return CGPoint(x: 100 + t * 300, y: 200)
    }
    for step in 1...10 {
        let t = CGFloat(step) / 10
        points.append(CGPoint(x: 400 - t * 55, y: 200 + t * 42))
    }
    for step in 1...10 {
        let t = CGFloat(step) / 10
        points.append(CGPoint(x: 345 + t * 55, y: 242 - t * 42))
    }
    for step in 1...10 {
        let t = CGFloat(step) / 10
        points.append(CGPoint(x: 400 - t * 55, y: 200 - t * 42))
    }

    guard case let .arrow(from, to)? = ShapeRecognizer.default.recognize(points) else {
        failures.append("a shaft with a V head should snap to an arrow")
        return
    }
    expect(to.x > from.x + 200, "arrow should keep the shaft length")
}

func testPolylineWingsBecomeAnArrow() {
    let corners = [
        CGPoint(x: 80, y: 200),
        CGPoint(x: 400, y: 200),
        CGPoint(x: 340, y: 255),
        CGPoint(x: 340, y: 145)
    ]
    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 1.2)) {
    case let .arrow(from, to):
        expect(to.x > from.x, "polyline arrow should point along the shaft")
    case let other:
        expect(false, "a shaft-plus-wings polyline should be an arrow, got \(String(describing: other))")
    }
}

func testArrowIsHittableOnShaftAndWings() {
    let stroke = Stroke(
        points: [],
        color: .systemRed,
        width: 6,
        shape: .arrow(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 0))
    )
    expect(stroke.distance(to: CGPoint(x: 80, y: 0)) < 1, "shaft should be hittable")
    let wings = arrowheadPoints(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 200, y: 0), width: 6)
    expect(stroke.distance(to: wings.0) < 2, "arrow wing should be hittable")
    expect(stroke.distance(to: CGPoint(x: 80, y: 80)) > 40, "far from the arrow should miss")
}

func testTextStrokeIsHittableInItsFrame() {
    let stroke = Stroke(
        points: [CGPoint(x: 40, y: 80)],
        color: .white,
        width: 8,
        kind: .text,
        text: "Hello"
    )
    expect(stroke.distance(to: CGPoint(x: 50, y: 90)) == 0, "a point inside the text frame should hit")
    expect(stroke.distance(to: CGPoint(x: 400, y: 400)) > 50, "a distant point should miss the text")
}

func testFadeRemovesOnlyOldStrokes() {
    var state = DrawingState()
    state.add(
        Stroke(
            points: [.zero],
            color: .systemRed,
            width: 4,
            createdAt: Date().addingTimeInterval(-10)
        )
    )
    state.add(
        Stroke(
            points: [CGPoint(x: 5, y: 5)],
            color: .systemBlue,
            width: 4,
            createdAt: Date()
        )
    )
    expect(state.removeExpired(olderThan: 3) == 1, "only the old stroke should expire")
    expect(state.strokes.count == 1, "the fresh stroke should remain")
    expect(state.strokes[0].color == .systemBlue, "the remaining stroke should be the new one")
}

// MARK: - Transform, resampling, rotated fits, and endpoint snapping

func testShapeTransformScalesAndRotatesALine() {
    let shape = RecognizedShape.line(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 200, y: 100))
    let pivot = shape.pivot
    let scaled = shape.transformed(scale: 2, around: pivot, rotation: 0)
    guard case let .line(from, to) = scaled else {
        expect(false, "a transformed line should stay a line")
        return
    }
    expect(abs(SelfTest.distance(from, to) - 400) < 1, "scale 2 should double the length")

    let rotated = shape.transformed(scale: 1, around: pivot, rotation: .pi / 2)
    guard case let .line(a, b) = rotated else {
        expect(false, "a rotated line should stay a line")
        return
    }
    expect(abs(a.x - b.x) < 1, "a 90° rotation of a horizontal line should be vertical")
}

func testCommitPolicyRequiresAdjustingPhase() {
    expect(StrokeCommitPolicy.shouldCommitShape(phase: .drawing) == false, "drawing phase must stay freehand")
    expect(StrokeCommitPolicy.shouldCommitShape(phase: .adjusting) == true, "adjusting phase commits the shape")
}

func testFailedHoldFeedbackOnlyWhenSnapMisses() {
    expect(
        FailedHoldFeedback.shouldCue(snapEnabled: true, isInkTool: true, recognized: false),
        "failed hold with snap on should cue"
    )
    expect(
        FailedHoldFeedback.shouldCue(snapEnabled: true, isInkTool: true, recognized: true) == false,
        "successful recognize should not cue"
    )
    expect(
        FailedHoldFeedback.shouldCue(snapEnabled: false, isInkTool: true, recognized: false) == false,
        "snap off should not cue"
    )
    expect(
        FailedHoldFeedback.shouldCue(snapEnabled: true, isInkTool: false, recognized: false) == false,
        "non-ink tools should not cue"
    )
}

func testUndoRemovesAddedStroke() {
    var state = DrawingState()
    state.add(
        Stroke(
            points: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)],
            color: .systemRed,
            width: 4
        )
    )
    expect(state.strokes.count == 1, "add should append one stroke")
    state.undo()
    expect(state.strokes.isEmpty, "undo after add should remove the stroke")
}

func testUndoRestoresMovedStroke() {
    var state = DrawingState()
    let original = Stroke(
        points: [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0)],
        color: .systemBlue,
        width: 4,
        shape: .line(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 40, y: 0))
    )
    state.add(original)
    let beforeMove = state.strokes[0]
    expect(state.moveStroke(at: 0, by: CGPoint(x: 0, y: 25)), "move should succeed")
    state.commitMove(at: 0, from: beforeMove)
    guard case let .line(_, to)? = state.strokes[0].shape else {
        expect(false, "moved stroke should keep a line")
        return
    }
    expect(abs(to.y - 25) < 0.01, "shape should sit at new y")
    state.undo()
    guard case let .line(from, restoredTo)? = state.strokes[0].shape else {
        expect(false, "undo should restore a line")
        return
    }
    expect(abs(from.y) < 0.01 && abs(restoredTo.y) < 0.01, "undo move should restore original geometry")
    expect(state.strokes.count == 1, "undo move must not remove the stroke")
}

func testCommitMoveNoopsWhenUnchanged() {
    var state = DrawingState()
    let stroke = Stroke(
        points: [CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 1)],
        color: .systemRed,
        width: 3
    )
    state.add(stroke)
    let before = state.strokes[0]
    state.commitMove(at: 0, from: before)
    expect(state.undoStack.count == 1, "unchanged move should not push a second undo entry")
    state.undo()
    expect(state.strokes.isEmpty, "only the add command should remain to undo")
}

func testScribbleDoesNotSnapToTriangle() {
    // Dense noisy scribble inside a small region — should stay freehand, not a triangle.
    var jitter = Jitter(seed: 909)
    let points = (0..<80).map { step -> CGPoint in
        let t = CGFloat(step) / 80
        return CGPoint(
            x: 200 + cos(t * 14) * 18 + jitter.next(4),
            y: 200 + sin(t * 11) * 18 + jitter.next(4)
        )
    }
    let result = ShapeRecognizer.default.recognize(points)
    if case .polygon? = result {
        expect(false, "a tight scribble must not become a triangle/polygon")
    }
}

func testBoxWithStrongCornersBeatsSoftCircle() {
    // Four clear sides with corner pauses — must remain a rectangle, not an ellipse.
    let corners = [
        CGPoint(x: 100, y: 100),
        CGPoint(x: 280, y: 100),
        CGPoint(x: 280, y: 250),
        CGPoint(x: 100, y: 250),
        CGPoint(x: 100, y: 108)
    ]
    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 2.5)) {
    case .rectangle?, .polygon?:
        break
    case let other:
        expect(false, "cornered box should not become \(String(describing: other))")
    }
}

func testResampleIsSparseDenseInvariantForACircle() {
    let dense = (0...120).map { step -> CGPoint in
        let angle = CGFloat(step) / 120 * 2 * .pi
        return CGPoint(x: 300 + cos(angle) * 90, y: 300 + sin(angle) * 90)
    }
    let sparse = stride(from: 0, through: 120, by: 4).map { step -> CGPoint in
        let angle = CGFloat(step) / 120 * 2 * .pi
        return CGPoint(x: 300 + cos(angle) * 90, y: 300 + sin(angle) * 90)
    }

    guard case let .ellipse(_, denseRadii, _)? = ShapeRecognizer.default.recognize(dense),
          case let .ellipse(_, sparseRadii, _)? = ShapeRecognizer.default.recognize(sparse)
    else {
        expect(false, "dense and sparse circles should both recognize")
        return
    }
    expect(abs(denseRadii.width - sparseRadii.width) < 6, "resample should keep radius stable across density")
}

func testRotatedEllipseIsRecognized() {
    let rotation: CGFloat = .pi / 6
    let rx: CGFloat = 140
    let ry: CGFloat = 60
    let center = CGPoint(x: 320, y: 240)
    var jitter = Jitter(seed: 0xE11)
    let points = (0...80).map { step -> CGPoint in
        let angle = CGFloat(step) / 80 * 2 * .pi * 0.95
        let lx = cos(angle) * rx
        let ly = sin(angle) * ry
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        return CGPoint(
            x: center.x + lx * cosR - ly * sinR + jitter.next(2),
            y: center.y + lx * sinR + ly * cosR + jitter.next(2)
        )
    }

    guard case let .ellipse(foundCenter, radii, foundRotation)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a tilted oval should snap to a rotated ellipse")
        return
    }
    expect(abs(foundCenter.x - center.x) < 12 && abs(foundCenter.y - center.y) < 12, "centre should match")
    expect(max(radii.width, radii.height) / min(radii.width, radii.height) > 1.6, "aspect should stay oval")
    let angleDelta = abs(atan2(sin(foundRotation - rotation), cos(foundRotation - rotation)))
    expect(angleDelta < 0.35 || abs(angleDelta - .pi) < 0.35, "rotation should be near 30°, got \(foundRotation)")
}

func testNearSquareRegularizesToRightAngles() {
    let corners = [
        CGPoint(x: 200, y: 120),
        CGPoint(x: 310, y: 205),
        CGPoint(x: 225, y: 315),
        CGPoint(x: 115, y: 230),
        CGPoint(x: 200, y: 120)
    ]
    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 1.5)) {
    case let .polygon(found):
        expect(found.count == 4, "a near-square should keep four corners")
        for index in 0..<4 {
            let angle = ShapeRecognizer.turnAngle(
                found[(index + 3) % 4],
                found[index],
                found[(index + 1) % 4]
            )
            expect(abs(angle - 90) < 8, "regularized corners should be ~90°, got \(angle)")
        }
    case .rectangle:
        break
    default:
        expect(false, "a near-square should snap to a rectangle or polygon")
    }
}

func testEndpointSnapJoinsNearbyLineEnds() {
    let existing = Stroke(
        points: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)],
        color: .systemRed,
        width: 4,
        shape: .line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100))
    )
    let candidate = RecognizedShape.line(
        from: CGPoint(x: 208, y: 104),
        to: CGPoint(x: 300, y: 200)
    )
    let snapped = EndpointSnap.snap(candidate, onto: [existing], threshold: 14)
    guard case let .line(from, to) = snapped else {
        expect(false, "endpoint snap should keep a line")
        return
    }
    expect(abs(from.x - 200) < 0.01 && abs(from.y - 100) < 0.01, "near end should snap to the anchor")
    expect(abs(to.x - 300) < 0.01 && abs(to.y - 200) < 0.01, "far end should stay put")
}

func testNearlyOpenOvalStillSnaps() {
    // ~300° oval with a real endpoint gap — should still become an ellipse on hold.
    var jitter = Jitter(seed: 0x0FA2)
    let points = (0...70).map { step -> CGPoint in
        let angle = CGFloat(step) / 70 * (2 * .pi * 300 / 360)
        return CGPoint(
            x: 300 + cos(angle) * 150 + jitter.next(4),
            y: 300 + sin(angle) * 70 + jitter.next(4)
        )
    }

    guard case let .ellipse(_, radii, _)? = ShapeRecognizer.default.recognize(points) else {
        expect(false, "a nearly-open oval should snap to an ellipse, got \(String(describing: ShapeRecognizer.default.recognize(points)))")
        return
    }
    expect(radii.width > radii.height * 1.4, "it should stay oval, got \(radii)")
}

func testShakyIsoscelesTriangleSnaps() {
    let corners = [
        CGPoint(x: 250, y: 80),
        CGPoint(x: 380, y: 320),
        CGPoint(x: 120, y: 320),
        CGPoint(x: 250, y: 80)
    ]
    switch ShapeRecognizer.default.recognize(strokePath(through: corners, wobble: 4)) {
    case let .polygon(found):
        expect(found.count == 3, "an isosceles triangle should keep three corners, got \(found.count)")
        let edges = [
            hypot(found[0].x - found[1].x, found[0].y - found[1].y),
            hypot(found[1].x - found[2].x, found[1].y - found[2].y),
            hypot(found[2].x - found[0].x, found[2].y - found[0].y)
        ]
        let sorted = edges.sorted()
        // After regularization the two long legs should be nearly equal.
        expect(abs(sorted[1] - sorted[2]) / sorted[2] < 0.08, "legs should be cleaned to near-equal")
    default:
        expect(false, "a shaky isosceles triangle should snap to a polygon")
    }
}

enum SelfTest {
    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

// MARK: - Run

testDrawingState()
testBrandAssetFilesExist()
testStraightLineSnapsToHorizontal()
testDiagonalLineKeepsItsAngle()
testCircleBecomesEllipse()
testRectangleSnapsToBoundingBox()
testTriangleBecomesPolygon()
testScribbleIsNotRecognized()
testTooSmallOrTooShortInputIsIgnored()
testCircleFitResistsAnOutlierWobble()
testOvalStaysAnOval()
testSquareIsNotMistakenForACircle()
testLineIgnoresEndHook()
testLineEndpointsSpanTheStroke()
testStrokeDistanceForFreehandAndShapes()
testEraserRemovesOnlyNearbyStrokes()
testBracketStraightensIntoRightAngles()
testCornerStraightensIntoTwoSegments()
testGentleArcDoesNotStraighten()
testNearlyStraightStrokeStaysALine()
testNearlyClosedCircleStillSnaps()
testHalfCircleIsNotSnappedToACircle()
testCircleFitRecoversCenterAndRadius()
testRotatedSquareBecomesAClosedPolygon()
testEraserHitsASnappedPolyline()
testSloppyCircleStillSnaps()
testSloppyOvalStillSnaps()
testSloppyTriangleSnaps()
testPentagonAndHexagonSnap()
testZigZagSnapsToAMultiPointLine()
testShallowBendIsKeptAsTwoSegments()
testWavyLineIsNotStraightened()
testSpiralIsNotSnappedToACircle()
testFreehandArrowheadSnapsToArrow()
testPolylineWingsBecomeAnArrow()
testArrowIsHittableOnShaftAndWings()
testTextStrokeIsHittableInItsFrame()
testFadeRemovesOnlyOldStrokes()
testShapeTransformScalesAndRotatesALine()
testCommitPolicyRequiresAdjustingPhase()
testFailedHoldFeedbackOnlyWhenSnapMisses()
testUndoRemovesAddedStroke()
testUndoRestoresMovedStroke()
testCommitMoveNoopsWhenUnchanged()
testScribbleDoesNotSnapToTriangle()
testBoxWithStrongCornersBeatsSoftCircle()
testResampleIsSparseDenseInvariantForACircle()
testRotatedEllipseIsRecognized()
testNearSquareRegularizesToRightAngles()
testEndpointSnapJoinsNearbyLineEnds()
testNearlyOpenOvalStillSnaps()
testShakyIsoscelesTriangleSnaps()
testShakySquareNeverBecomesACircle()
testSlightlyWobblyCircleIsNotAnOval()
testOpenTriangleClosesInsteadOfPolyline()
testRightClickUndoCancelsInProgressWithoutUndo()
testShapeAdjustMathDampsSmallRotationAndClampsScale()
testShapeTranslationPreservesGeometry()
testRoundedCornerTriangleSnaps()
testNearlyOpenScaleneTriangleSnaps()
testStrokeTranslatedMovesFreehandAndShape()
testHitIndexPrefersTopmostStroke()

if failures.isEmpty {
    print("ScreenDrawStateTests passed")
} else {
    for failure in failures {
        print("FAIL: \(failure)")
    }
    exit(1)
}
