import AppKit
import Carbon.HIToolbox
#if canImport(ScreenDrawCore)
import ScreenDrawCore
#endif

enum DrawingTool: Int {
    case pen = 0
    case highlighter
    case arrow
    case text
    case eraser
}

func bezierPath(for shape: RecognizedShape, width: CGFloat = 6) -> NSBezierPath {
    switch shape {
    case let .line(from, to):
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        return path
    case let .arrow(from, to):
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        let wings = arrowheadPoints(from: from, to: to, width: width)
        path.move(to: wings.0)
        path.line(to: to)
        path.line(to: wings.1)
        return path
    case let .rectangle(rect):
        return NSBezierPath(rect: rect)
    case let .ellipse(center, radii, rotation):
        let path = NSBezierPath(
            ovalIn: CGRect(
                x: -radii.width,
                y: -radii.height,
                width: radii.width * 2,
                height: radii.height * 2
            )
        )
        var matrix = AffineTransform.identity
        matrix.translate(x: center.x, y: center.y)
        matrix.rotate(byRadians: rotation)
        path.transform(using: matrix)
        return path
    case let .polygon(corners):
        let path = NSBezierPath()
        guard let first = corners.first else { return path }
        path.move(to: first)
        for corner in corners.dropFirst() {
            path.line(to: corner)
        }
        path.close()
        return path
    case let .polyline(corners):
        let path = NSBezierPath()
        guard let first = corners.first else { return path }
        path.move(to: first)
        for corner in corners.dropFirst() {
            path.line(to: corner)
        }
        return path
    }
}

final class DrawingView: NSView, NSTextFieldDelegate {
    var strokeColor = NSColor.systemRed
    var strokeWidth: CGFloat = 6
    var isShapeSnappingEnabled = true
    var fadeEnabled = Preferences.fadeEnabled {
        didSet {
            Preferences.fadeEnabled = fadeEnabled
            refreshFadeTimer()
        }
    }
    var onEscape: (() -> Void)?
    var onStrokesChanged: (() -> Void)?
    /// Reports a failed hold-to-snap gesture so the app can provide feedback.
    var onSnapFailed: (() -> Void)?

    var tool: DrawingTool = .pen {
        didSet {
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }
    }

    private let recognizer = ShapeRecognizer.default
    private var state = DrawingState()
    private var activePoints: [CGPoint] = []
    private var snapPhase: StrokeSnapPhase = .drawing
    private var baseShape: RecognizedShape?
    private var adjustedShape: RecognizedShape?
    private var adjustPivot = CGPoint.zero
    private var adjustStartDistance: CGFloat = 1
    private var adjustStartAngle: CGFloat = 0
    private var adjustCurrentScale: CGFloat = 1
    private var adjustLastPoint: CGPoint?
    private var adjustIsMoving = false
    private var morphProgress: CGFloat = 1
    private var morphTimer: Timer?
    private var previewArrow: (CGPoint, CGPoint)?
    private var holdTimer: Timer?
    private var fadeTimer: Timer?
    private var failedHoldPulseTimer: Timer?
    private var failedHoldPulseUntil: Date?
    private var pointer: CGPoint?
    private var trackingArea: NSTrackingArea?
    private var textField: NSTextField?
    private var editingOrigin = CGPoint.zero
    private var rightClickDownPoint: CGPoint?
    private var lastRightClickActionAt: Date?
    private var selectedStrokeIndex: Int?
    private var isDraggingSelection = false
    private var dragLastPoint: CGPoint?
    private var dragStartStroke: Stroke?
    private var hoverOverSelectedStroke = false

    private let eraserRadius: CGFloat = 22
    private let holdDuration: TimeInterval = 0.35
    private let morphDuration: TimeInterval = 0.15
    private let failedHoldPulseDuration: TimeInterval = 0.2

    override var acceptsFirstResponder: Bool { true }
    var hasStrokes: Bool { !state.strokes.isEmpty }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshFadeTimer()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        NSColor(white: 0, alpha: 0.01).setFill()
        dirtyRect.fill()

        let now = Date()
        for (index, stroke) in state.strokes.enumerated() {
            let fade = opacity(for: stroke, now: now)
            guard fade > 0.01 else { continue }
            render(stroke, fade: fade)
            if selectedStrokeIndex == index {
                drawSelectionHighlight(for: stroke, fade: fade)
            }
        }

        if let adjustedShape {
            let shapeAlpha = morphProgress
            let freehandAlpha = max(0, 1 - morphProgress)
            if freehandAlpha > 0.02, !activePoints.isEmpty {
                render(
                    polyline(activePoints),
                    color: strokeColor,
                    width: strokeWidth,
                    kind: tool == .highlighter ? .highlighter : .pen,
                    fade: freehandAlpha
                )
            }
            render(
                bezierPath(for: adjustedShape, width: strokeWidth),
                color: strokeColor,
                width: strokeWidth,
                kind: tool == .highlighter ? .highlighter : .pen,
                fade: shapeAlpha
            )
        } else if let previewArrow {
            render(
                bezierPath(for: .arrow(from: previewArrow.0, to: previewArrow.1), width: strokeWidth),
                color: strokeColor,
                width: strokeWidth,
                kind: .pen,
                fade: 1
            )
        } else if !activePoints.isEmpty {
            let pulsing = failedHoldPulseUntil.map { Date() < $0 } ?? false
            let pulseColor: NSColor = pulsing
                ? strokeColor.blended(withFraction: 0.55, of: .white) ?? strokeColor
                : strokeColor
            render(
                polyline(activePoints),
                color: pulseColor,
                width: strokeWidth * (pulsing ? 1.15 : 1),
                kind: tool == .highlighter ? .highlighter : .pen,
                fade: 1
            )
        }

        if tool == .eraser, let pointer {
            drawEraserIndicator(at: pointer)
        }
    }

    override func resetCursorRects() {
        let cursor: NSCursor
        if isDraggingSelection {
            cursor = .closedHand
        } else if hoverOverSelectedStroke {
            cursor = .openHand
        } else {
            switch tool {
            case .eraser: cursor = .arrow
            case .text: cursor = .iBeam
            default: cursor = .crosshair
            }
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = location(for: event)
        if tool == .eraser {
            movePointer(to: point)
        }
        updateSelectionHover(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        if hoverOverSelectedStroke {
            hoverOverSelectedStroke = false
            window?.invalidateCursorRects(for: self)
        }
        guard tool == .eraser, let pointer else { return }
        self.pointer = nil
        setNeedsDisplay(indicatorRect(around: pointer))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        cancelHoldTimer()
        cancelMorph()
        resetSnapState()
        previewArrow = nil

        let point = location(for: event)

        if let index = selectedStrokeIndex,
           state.strokes.indices.contains(index),
           state.strokes[index].distance(to: point) <= state.strokes[index].pickRadius {
            isDraggingSelection = true
            dragLastPoint = point
            dragStartStroke = state.strokes[index]
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            return
        }

        // Empty click (or miss on selection) clears selection and continues with the tool.
        if selectedStrokeIndex != nil {
            clearSelection()
        }

        if tool == .text {
            commitTextIfNeeded()
            if let existing = hitText(at: point) {
                state.removeStrokes { $0.createdAt == existing.createdAt && $0.text == existing.text }
                onStrokesChanged?()
                beginText(at: existing.points.first ?? point, seed: existing.text ?? "")
                strokeColor = existing.color
                strokeWidth = existing.width
            } else {
                beginText(at: point)
            }
            return
        }

        commitTextIfNeeded()

        guard tool != .eraser else {
            movePointer(to: point)
            erase(at: point)
            return
        }

        if tool == .arrow {
            previewArrow = (point, point)
            needsDisplay = true
            return
        }

        snapPhase = .drawing
        activePoints = [point]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = location(for: event)

        if isDraggingSelection, let index = selectedStrokeIndex, let last = dragLastPoint {
            let delta = CGPoint(x: point.x - last.x, y: point.y - last.y)
            if state.moveStroke(at: index, by: delta) {
                dragLastPoint = point
                needsDisplay = true
                onStrokesChanged?()
            }
            return
        }

        if tool == .eraser {
            movePointer(to: point)
            erase(at: point)
            return
        }
        if tool == .text { return }

        if tool == .arrow {
            if let start = previewArrow?.0 {
                previewArrow = (start, point)
                needsDisplay = true
            }
            return
        }

        if snapPhase == .adjusting, let base = baseShape {
            updateAdjustment(to: point, base: base)
            needsDisplay = true
            return
        }

        guard let previous = activePoints.last else { return }
        let travelled = distance(previous, point)
        guard travelled > 1 else { return }

        activePoints.append(point)
        // Restart on every sampled move so a pause at the end of a stroke still snaps.
        scheduleHoldTimer()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if isDraggingSelection {
            if let index = selectedStrokeIndex, let previous = dragStartStroke {
                state.commitMove(at: index, from: previous)
            }
            isDraggingSelection = false
            dragLastPoint = nil
            dragStartStroke = nil
            updateSelectionHover(at: location(for: event))
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
            onStrokesChanged?()
            return
        }

        cancelHoldTimer()
        cancelMorph()
        let point = location(for: event)

        if tool == .eraser {
            movePointer(to: point)
            erase(at: point)
            return
        }
        if tool == .text { return }

        if tool == .arrow {
            if let start = previewArrow?.0, distance(start, point) > 8 {
                let shape = EndpointSnap.snap(
                    .arrow(from: start, to: point),
                    onto: state.strokes
                )
                state.add(
                    Stroke(
                        points: [start, point],
                        color: strokeColor,
                        width: strokeWidth,
                        shape: shape
                    )
                )
                onStrokesChanged?()
            }
            previewArrow = nil
            needsDisplay = true
            return
        }

        if activePoints.last.map({ distance($0, point) > 1 }) ?? true {
            activePoints.append(point)
        }

        let kind: StrokeKind = tool == .highlighter ? .highlighter : .pen
        if StrokeCommitPolicy.shouldCommitShape(phase: snapPhase), let shape = adjustedShape {
            let snapped = EndpointSnap.snap(shape, onto: state.strokes)
            state.add(
                Stroke(points: activePoints, color: strokeColor, width: strokeWidth, shape: snapped, kind: kind)
            )
        } else if !activePoints.isEmpty {
            state.add(Stroke(points: activePoints, color: strokeColor, width: strokeWidth, kind: kind))
        }

        resetSnapState()
        activePoints.removeAll(keepingCapacity: true)
        needsDisplay = true
        onStrokesChanged?()
    }

    override func otherMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // Scroll-wheel click: select topmost stroke under the pointer (or clear).
        cancelHoldTimer()
        cancelMorph()
        resetSnapState()
        previewArrow = nil
        activePoints.removeAll(keepingCapacity: true)
        isDraggingSelection = false
        dragLastPoint = nil
        dragStartStroke = nil

        let point = location(for: event)
        if let index = state.hitIndex(at: point) {
            selectedStrokeIndex = index
        } else {
            selectedStrokeIndex = nil
        }
        updateSelectionHover(at: point)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        rightClickDownPoint = location(for: event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        // Travel is measured on up; keep the event from falling through.
        _ = event
    }

    override func rightMouseUp(with event: NSEvent) {
        let point = location(for: event)
        let origin = rightClickDownPoint ?? point
        rightClickDownPoint = nil

        let travel = hypot(point.x - origin.x, point.y - origin.y)
        let elapsed = lastRightClickActionAt.map { Date().timeIntervalSince($0) }
        let hasInProgress =
            !activePoints.isEmpty
            || previewArrow != nil
            || snapPhase == .adjusting

        switch RightClickUndoPolicy.action(
            hasInProgress: hasInProgress,
            timeSinceLastAction: elapsed,
            clickCount: event.clickCount,
            travel: travel
        ) {
        case .ignore:
            return
        case .cancelInProgress:
            cancelHoldTimer()
            cancelMorph()
            resetSnapState()
            previewArrow = nil
            activePoints.removeAll(keepingCapacity: true)
            lastRightClickActionAt = Date()
            needsDisplay = true
        case .undoLast:
            undo()
            lastRightClickActionAt = Date()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            if textField != nil {
                cancelText()
                return
            }
            if snapPhase == .adjusting {
                // Reject the snap and keep freehand for this stroke.
                cancelHoldTimer()
                cancelMorph()
                resetSnapState()
                snapPhase = .drawing
                needsDisplay = true
                return
            }
            if selectedStrokeIndex != nil {
                clearSelection()
                return
            }
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    func undo() {
        commitTextIfNeeded()
        clearSelection()
        state.undo()
        needsDisplay = true
        onStrokesChanged?()
    }

    func clear() {
        cancelHoldTimer()
        cancelMorph()
        commitTextIfNeeded()
        clearSelection()
        state.clear()
        activePoints.removeAll()
        resetSnapState()
        previewArrow = nil
        needsDisplay = true
        onStrokesChanged?()
    }

    func writePNG(to url: URL) throws {
        commitTextIfNeeded()
        let savedPointer = pointer
        pointer = nil
        defer { pointer = savedPointer }

        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else {
            throw ExportError.couldNotCreateBitmap
        }
        cacheDisplay(in: bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ExportError.couldNotEncodePNG
        }
        try data.write(to: url, options: .atomic)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitTextIfNeeded()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitTextIfNeeded()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelText()
            return true
        }
        return false
    }

    // MARK: - Erasing

    private func erase(at point: CGPoint) {
        clearSelection()
        guard state.eraseStrokes(near: point, radius: eraserRadius) > 0 else { return }
        needsDisplay = true
        onStrokesChanged?()
    }

    private func movePointer(to point: CGPoint) {
        let previous = pointer
        pointer = point
        if let previous {
            setNeedsDisplay(indicatorRect(around: previous))
        }
        setNeedsDisplay(indicatorRect(around: point))
    }

    private func indicatorRect(around point: CGPoint) -> NSRect {
        NSRect(
            x: point.x - eraserRadius - 2,
            y: point.y - eraserRadius - 2,
            width: (eraserRadius + 2) * 2,
            height: (eraserRadius + 2) * 2
        )
    }

    private func drawEraserIndicator(at point: CGPoint) {
        let circle = NSRect(
            x: point.x - eraserRadius,
            y: point.y - eraserRadius,
            width: eraserRadius * 2,
            height: eraserRadius * 2
        )
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let outline = NSBezierPath(ovalIn: circle)
        outline.lineWidth = 1.5
        NSColor.white.withAlphaComponent(0.9).setStroke()
        outline.stroke()
    }

    // MARK: - Text

    private func beginText(at point: CGPoint, seed: String = "") {
        let field = NSTextField(frame: NSRect(x: point.x, y: point.y - 4, width: 360, height: 34))
        field.font = NSFont.systemFont(ofSize: max(14, strokeWidth * 2.6), weight: .medium)
        field.textColor = strokeColor
        field.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        field.drawsBackground = true
        field.isBezeled = false
        field.isBordered = false
        field.focusRingType = .none
        field.placeholderString = "Type…"
        field.stringValue = seed
        field.delegate = self
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
        editingOrigin = point
    }

    private func commitTextIfNeeded() {
        guard let textField else { return }
        let value = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        textField.removeFromSuperview()
        self.textField = nil
        window?.makeFirstResponder(self)
        guard !value.isEmpty else { return }
        state.add(
            Stroke(
                points: [editingOrigin],
                color: strokeColor,
                width: strokeWidth,
                kind: .text,
                text: value
            )
        )
        needsDisplay = true
        onStrokesChanged?()
    }

    private func cancelText() {
        textField?.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
    }

    private func hitText(at point: CGPoint) -> Stroke? {
        state.strokes.reversed().first { $0.kind == .text && $0.distance(to: point) == 0 }
    }

    // MARK: - Hold to snap

    private func scheduleHoldTimer() {
        cancelHoldTimer()
        guard isShapeSnappingEnabled, tool == .pen || tool == .highlighter else { return }
        guard snapPhase == .drawing else { return }

        let timer = Timer(timeInterval: holdDuration, repeats: false) { [weak self] _ in
            self?.enterAdjustingPhase()
        }
        RunLoop.current.add(timer, forMode: .common)
        holdTimer = timer
    }

    private func cancelHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = nil
    }

    private func enterAdjustingPhase() {
        holdTimer = nil
        guard isShapeSnappingEnabled, tool == .pen || tool == .highlighter else { return }
        let isInkTool = tool == .pen || tool == .highlighter
        guard let shape = recognizer.recognize(activePoints) else {
            if FailedHoldFeedback.shouldCue(
                snapEnabled: isShapeSnappingEnabled,
                isInkTool: isInkTool,
                recognized: false
            ) {
                presentFailedHoldCue()
            }
            return
        }

        let pivot = shape.pivot
        let pointer = activePoints.last ?? pivot
        let dx = pointer.x - pivot.x
        let dy = pointer.y - pivot.y
        baseShape = shape
        adjustedShape = shape
        adjustPivot = pivot
        adjustStartDistance = ShapeAdjustMath.startDistance(fromPointerToPivot: hypot(dx, dy))
        adjustStartAngle = atan2(dy, dx)
        adjustCurrentScale = 1
        adjustLastPoint = pointer
        adjustIsMoving = false
        snapPhase = .adjusting
        startMorph()
        needsDisplay = true
    }

    private func updateAdjustment(to point: CGPoint, base: RecognizedShape) {
        let dx = point.x - adjustPivot.x
        let dy = point.y - adjustPivot.y
        let distance = hypot(dx, dy)
        let zone = ShapeAdjustMath.moveZoneRadius(startDistance: adjustStartDistance)

        if distance <= zone {
            if !adjustIsMoving {
                adjustIsMoving = true
                if let current = adjustedShape {
                    baseShape = current
                    adjustedShape = current
                    adjustPivot = current.pivot
                }
            }
            if let last = adjustLastPoint {
                let delta = CGPoint(x: point.x - last.x, y: point.y - last.y)
                if let current = adjustedShape {
                    let moved = current.translated(by: delta)
                    adjustedShape = moved
                    baseShape = moved
                    adjustPivot = moved.pivot
                }
            }
            adjustLastPoint = point
            morphProgress = 1
            return
        }

        if adjustIsMoving {
            adjustIsMoving = false
            if let current = adjustedShape {
                baseShape = current
                adjustPivot = current.pivot
            }
            let rdx = point.x - adjustPivot.x
            let rdy = point.y - adjustPivot.y
            adjustStartDistance = ShapeAdjustMath.startDistance(fromPointerToPivot: hypot(rdx, rdy))
            adjustStartAngle = atan2(rdy, rdx)
            adjustCurrentScale = 1
        }

        let scale = ShapeAdjustMath.clampedScale(
            distance: max(1, distance),
            startDistance: adjustStartDistance,
            previousScale: adjustCurrentScale
        )
        let rotation = ShapeAdjustMath.dampedRotation(atan2(dy, dx) - adjustStartAngle)
        let source = baseShape ?? base
        adjustedShape = source.transformed(scale: scale, around: adjustPivot, rotation: rotation)
        adjustCurrentScale = scale
        adjustLastPoint = point
        morphProgress = 1
    }

    private func resetSnapState() {
        snapPhase = .drawing
        baseShape = nil
        adjustedShape = nil
        morphProgress = 1
        adjustCurrentScale = 1
        adjustLastPoint = nil
        adjustIsMoving = false
    }

    private func startMorph() {
        cancelMorph()
        morphProgress = 0
        let started = Date()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            let t = Date().timeIntervalSince(started) / self.morphDuration
            self.morphProgress = CGFloat(min(1, max(0, t)))
            self.needsDisplay = true
            if t >= 1 {
                timer.invalidate()
                self.morphTimer = nil
            }
        }
        RunLoop.current.add(timer, forMode: .common)
        morphTimer = timer
    }

    private func cancelMorph() {
        morphTimer?.invalidate()
        morphTimer = nil
        morphProgress = 1
    }

    // MARK: - Fade

    private func refreshFadeTimer() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        guard fadeEnabled else { return }
        let timer = Timer(timeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            self?.tickFade()
        }
        RunLoop.current.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func tickFade() {
        if state.removeExpired(olderThan: Preferences.fadeDuration) > 0 {
            if let index = selectedStrokeIndex, !state.strokes.indices.contains(index) {
                clearSelection()
            }
            onStrokesChanged?()
        }
        needsDisplay = true
    }

    private func opacity(for stroke: Stroke, now: Date) -> CGFloat {
        guard fadeEnabled else { return 1 }
        let remaining = Preferences.fadeDuration - now.timeIntervalSince(stroke.createdAt)
        if remaining <= 0 { return 0 }
        if remaining < 0.45 { return CGFloat(remaining / 0.45) }
        return 1
    }

    // MARK: - Rendering

    private func clearSelection() {
        selectedStrokeIndex = nil
        isDraggingSelection = false
        dragLastPoint = nil
        dragStartStroke = nil
        if hoverOverSelectedStroke {
            hoverOverSelectedStroke = false
            window?.invalidateCursorRects(for: self)
        }
        needsDisplay = true
    }

    private func updateSelectionHover(at point: CGPoint) {
        let hovering: Bool
        if let index = selectedStrokeIndex,
           state.strokes.indices.contains(index),
           state.strokes[index].distance(to: point) <= state.strokes[index].pickRadius {
            hovering = true
        } else {
            hovering = false
        }
        guard hovering != hoverOverSelectedStroke else { return }
        hoverOverSelectedStroke = hovering
        window?.invalidateCursorRects(for: self)
    }

    private func presentFailedHoldCue() {
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        failedHoldPulseTimer?.invalidate()
        failedHoldPulseUntil = Date().addingTimeInterval(failedHoldPulseDuration)
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            self.needsDisplay = true
            if let until = self.failedHoldPulseUntil, Date() >= until {
                self.failedHoldPulseUntil = nil
                timer.invalidate()
                self.failedHoldPulseTimer = nil
            }
        }
        RunLoop.current.add(timer, forMode: .common)
        failedHoldPulseTimer = timer
        needsDisplay = true
        onSnapFailed?()
    }

    private func drawSelectionHighlight(for stroke: Stroke, fade: CGFloat) {
        let path: NSBezierPath
        if stroke.kind == .text {
            let frame = stroke.textFrame.insetBy(dx: -4, dy: -3)
            if frame.isNull || frame.isEmpty { return }
            path = NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3)
        } else if let shape = stroke.shape {
            path = bezierPath(for: shape, width: stroke.width)
        } else {
            path = polyline(stroke.points)
        }
        guard !path.isEmpty else { return }

        let halo = path.copy() as? NSBezierPath ?? path
        let dash: [CGFloat] = [5, 4]
        halo.setLineDash(dash, count: dash.count, phase: 0)
        halo.lineWidth = max(stroke.width + 4, 8)
        halo.lineCapStyle = .round
        halo.lineJoinStyle = .round
        NSColor.white.withAlphaComponent(0.85 * fade).setStroke()
        halo.stroke()
        NSColor.black.withAlphaComponent(0.35 * fade).setStroke()
        halo.lineWidth = max(stroke.width + 2, 6)
        halo.stroke()
    }

    private func render(_ stroke: Stroke, fade: CGFloat) {
        if stroke.kind == .text, let text = stroke.text, let origin = stroke.points.first {
            let color = stroke.color.withAlphaComponent(stroke.color.alphaComponent * fade)
            let font = NSFont.systemFont(ofSize: stroke.fontSize, weight: .medium)
            (text as NSString).draw(
                at: origin,
                withAttributes: [.font: font, .foregroundColor: color]
            )
            return
        }

        let path: NSBezierPath
        if let shape = stroke.shape {
            path = bezierPath(for: shape, width: stroke.width)
        } else {
            path = polyline(stroke.points)
        }
        render(path, color: stroke.color, width: stroke.width, kind: stroke.kind, fade: fade)
    }

    private func polyline(_ points: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.line(to: first)
        } else {
            for point in points.dropFirst() {
                path.line(to: point)
            }
        }
        return path
    }

    private func render(
        _ path: NSBezierPath,
        color: NSColor,
        width: CGFloat,
        kind: StrokeKind,
        fade: CGFloat
    ) {
        guard !path.isEmpty else { return }
        let highlighter = kind == .highlighter
        let alpha = (highlighter ? min(0.42, color.alphaComponent) : color.alphaComponent) * fade
        color.withAlphaComponent(alpha).setStroke()
        path.lineWidth = highlighter ? width * 2.4 : width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    private func location(for event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    private enum ExportError: LocalizedError {
        case couldNotCreateBitmap
        case couldNotEncodePNG

        var errorDescription: String? {
            switch self {
            case .couldNotCreateBitmap:
                return "Could not create an image for the drawing."
            case .couldNotEncodePNG:
                return "Could not encode the drawing as a PNG."
            }
        }
    }
}
