import AppKit

/// Click-through overlay that draws the cursor halo and optional spotlight.
/// Sits above the drawing canvas and below the toolbar; `ignoresMouseEvents` is always on
/// so clicks reach the drawing overlay or the desktop underneath.
final class PresentationOverlay {
    private let panel: NSPanel
    private let canvas: PresentationView
    private var globalMonitor: Any?
    private var localMonitor: Any?

    var haloEnabled: Bool {
        get { canvas.haloEnabled }
        set {
            canvas.haloEnabled = newValue
            Preferences.haloEnabled = newValue
            refreshVisibility()
        }
    }

    var spotlightEnabled: Bool {
        get { canvas.spotlightEnabled }
        set {
            canvas.spotlightEnabled = newValue
            Preferences.spotlightEnabled = newValue
            refreshVisibility()
        }
    }

    init() {
        canvas = PresentationView(frame: .zero)
        canvas.autoresizingMask = [.width, .height]
        canvas.haloEnabled = Preferences.haloEnabled
        canvas.spotlightEnabled = Preferences.spotlightEnabled

        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = canvas

        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        ) { [weak self] _ in
            self?.followCursor()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        ) { [weak self] event in
            self?.followCursor()
            return event
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshGeometry()
        }

        refreshGeometry()
        refreshVisibility()
        followCursor()
    }

    deinit {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
    }

    func refreshGeometry() {
        let screens = NSScreen.screens
        guard let first = screens.first else { return }
        let frame = screens.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        panel.setFrame(frame, display: true)
        canvas.frame = panel.contentView?.bounds ?? NSRect(origin: .zero, size: frame.size)
        followCursor()
    }

    private func refreshVisibility() {
        if canvas.haloEnabled || canvas.spotlightEnabled {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
        canvas.needsDisplay = true
    }

    private func followCursor() {
        guard panel.isVisible else { return }
        let screenPoint = NSEvent.mouseLocation
        let windowPoint = panel.convertPoint(fromScreen: screenPoint)
        canvas.pointer = canvas.convert(windowPoint, from: nil)
        canvas.needsDisplay = true
    }
}

private final class PresentationView: NSView {
    var pointer: CGPoint?
    var haloEnabled = true
    var spotlightEnabled = false
    var haloRadius: CGFloat = 30

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let pointer else { return }

        let hole = NSRect(
            x: pointer.x - haloRadius * 2.2,
            y: pointer.y - haloRadius * 2.2,
            width: haloRadius * 4.4,
            height: haloRadius * 4.4
        )

        if spotlightEnabled {
            let dim = NSBezierPath(rect: bounds)
            dim.append(NSBezierPath(ovalIn: hole))
            dim.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.48).setFill()
            dim.fill()
        }

        if haloEnabled {
            let ring = NSRect(
                x: pointer.x - haloRadius,
                y: pointer.y - haloRadius,
                width: haloRadius * 2,
                height: haloRadius * 2
            )
            NSColor.systemRed.withAlphaComponent(0.18).setFill()
            NSBezierPath(ovalIn: ring).fill()

            let outline = NSBezierPath(ovalIn: ring)
            outline.lineWidth = 3
            NSColor.systemRed.withAlphaComponent(0.92).setStroke()
            outline.stroke()
        }
    }
}
