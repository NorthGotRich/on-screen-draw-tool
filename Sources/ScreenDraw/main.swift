import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers
#if canImport(ScreenDrawCore)
import ScreenDrawCore
#endif

private let paletteColors: [(name: String, color: NSColor)] = [
    ("Red", .systemRed),
    ("Orange", .systemOrange),
    ("Yellow", .systemYellow),
    ("Green", .systemGreen),
    ("Blue", .systemBlue),
    ("White", .white),
    ("Black", .black)
]

private let paletteWidths: [CGFloat] = [3, 6, 10, 16]

private func colorSwatch(for color: NSColor) -> NSImage {
    let image = NSImage(size: NSSize(width: 16, height: 16))
    image.lockFocus()
    let circle = NSRect(x: 2, y: 2, width: 12, height: 12)
    color.setFill()
    NSBezierPath(ovalIn: circle).fill()
    NSColor.separatorColor.setStroke()
    let border = NSBezierPath(ovalIn: circle)
    border.lineWidth = 1
    border.stroke()
    image.unlockFocus()
    return image
}

/// Chisel-tip marker silhouette so the highlighter segment doesn't look like another pen.
private func highlighterIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
        NSGraphicsContext.current?.shouldAntialias = true
        NSColor.labelColor.setFill()

        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX, yBy: rect.midY)
        transform.rotate(byDegrees: -48)
        transform.concat()

        let tip = NSBezierPath()
        tip.move(to: CGPoint(x: 4.0, y: -3.4))
        tip.line(to: CGPoint(x: 7.8, y: -1.5))
        tip.line(to: CGPoint(x: 7.8, y: 1.5))
        tip.line(to: CGPoint(x: 4.0, y: 3.4))
        tip.close()
        tip.fill()

        NSBezierPath(
            roundedRect: NSRect(x: -4.6, y: -2.7, width: 9.2, height: 5.4),
            xRadius: 0.9,
            yRadius: 0.9
        ).fill()

        NSBezierPath(
            roundedRect: NSRect(x: -8.4, y: -3.0, width: 4.4, height: 6.0),
            xRadius: 1.2,
            yRadius: 1.2
        ).fill()

        NSBezierPath(
            roundedRect: NSRect(x: -7.6, y: 2.3, width: 2.5, height: 3.4),
            xRadius: 0.5,
            yRadius: 0.5
        ).fill()

        return true
    }
    image.isTemplate = true
    return image
}

private enum BrandImage {
    static func png(_ name: String) -> NSImage? {
        if let named = NSImage(named: name) {
            return named
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }

    static func template(_ name: String, pointSize: CGFloat) -> NSImage? {
        guard let original = png(name), let image = original.copy() as? NSImage else {
            return nil
        }
        image.isTemplate = true
        image.size = NSSize(width: pointSize, height: pointSize)
        return image
    }

    static func menuBarPencil() -> NSImage? {
        template("MenuBarPencil", pointSize: 18)
    }

    static func toolbarPencil() -> NSImage? {
        template("ToolbarPencil", pointSize: 16)
    }
}

private func widthPreview(for width: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: 24, height: 16))
    image.lockFocus()
    NSColor.labelColor.setStroke()
    let path = NSBezierPath()
    path.lineWidth = max(1, width / 2)
    path.lineCapStyle = .round
    path.move(to: NSPoint(x: 4, y: 8))
    path.line(to: NSPoint(x: 20, y: 8))
    path.stroke()
    image.unlockFocus()
    return image
}

private final class DrawingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ToolbarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    private var overlay: DrawingPanel!
    private var drawingView: DrawingView!
    private var toolbar: ToolbarPanel!
    private var presentation: PresentationOverlay!
    private var statusItem: NSStatusItem!
    private var aboutWindow: NSWindow?

    private var toggleItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var snapItem: NSMenuItem!
    private var penItem: NSMenuItem!
    private var highlighterItem: NSMenuItem!
    private var arrowItem: NSMenuItem!
    private var textItem: NSMenuItem!
    private var eraserItem: NSMenuItem!
    private var haloItem: NSMenuItem!
    private var spotlightItem: NSMenuItem!
    private var fadeItem: NSMenuItem!
    private var shortcutItem: NSMenuItem!
    private var colorMenu: NSMenu!
    private var widthMenu: NSMenu!

    private var toggleButton: NSButton!
    private var snapButton: NSButton!
    private var haloButton: NSButton!
    private var spotlightButton: NSButton!
    private var fadeButton: NSButton!
    private var undoButton: NSButton!
    private var clearButton: NSButton!
    private var exportButton: NSButton!
    private var toolControl: NSSegmentedControl!
    private var customColorButton: NSButton!
    private var colorControl: NSSegmentedControl!
    private var widthControl: NSSegmentedControl!

    private var localMonitor: Any?
    private var drawingHotKey: EventHotKeyRef?
    private var haloHotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var drawingMode = false
    private var capturingHotKey = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        createMainMenu()
        createOverlay()
        presentation = PresentationOverlay()
        createToolbar()
        createStatusItem()
        installHotKeyHandler()
        registerGlobalHotKeys()

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }

        syncInterface()
        showToolbar(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        if let drawingHotKey {
            UnregisterEventHotKey(drawingHotKey)
        }
        if let haloHotKey {
            UnregisterEventHotKey(haloHotKey)
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showToolbar(nil)
        return true
    }

    // MARK: - Actions

    @objc private func toggleDrawingMode() {
        setDrawingMode(!drawingMode)
    }

    @objc private func showToolbar(_ sender: Any?) {
        positionToolbar()
        toolbar.orderFrontRegardless()
    }

    @objc private func hideToolbar(_ sender: Any?) {
        toolbar.orderOut(nil)
    }

    @objc private func showAbout() {
        if aboutWindow == nil {
            aboutWindow = makeAboutWindow()
        }
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow?.center()
        aboutWindow?.makeKeyAndOrderFront(nil)
        aboutWindow?.orderFrontRegardless()
    }

    private func makeAboutWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "About Screen Draw"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)

        func label(_ text: String, font: NSFont, color: NSColor = .labelColor) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.font = font
            field.textColor = color
            field.alignment = .center
            return field
        }

        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.wantsLayer = true
        icon.layer?.masksToBounds = true
        icon.layer?.cornerCurve = .continuous
        icon.layer?.cornerRadius = 18
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 80),
            icon.heightAnchor.constraint(equalToConstant: 80)
        ])

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let copyright = Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String
            ?? "© 2026 North"

        let blurb = NSTextField(wrappingLabelWithString: "Draw on your screen. Nothing leaves your Mac.")
        blurb.font = .systemFont(ofSize: 12)
        blurb.textColor = .secondaryLabelColor
        blurb.alignment = .center
        blurb.preferredMaxLayoutWidth = 264

        let versionLabel = label("Version \(version)", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        let stack = NSStackView(views: [
            icon,
            label("Screen Draw", font: .systemFont(ofSize: 20, weight: .semibold)),
            versionLabel,
            blurb,
            label(copyright, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setCustomSpacing(14, after: icon)
        stack.setCustomSpacing(14, after: versionLabel)
        stack.edgeInsets = NSEdgeInsets(top: 36, left: 28, bottom: 24, right: 28)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 320)
        ])
        window.setContentSize(stack.fittingSize)
        window.center()
        return window
    }

    @objc private func undo() {
        drawingView.undo()
    }

    @objc private func clear() {
        drawingView.clear()
    }

    @objc private func toggleShapeSnapping() {
        drawingView.isShapeSnappingEnabled.toggle()
        syncInterface()
    }

    @objc private func toggleHalo() {
        presentation.haloEnabled.toggle()
        syncInterface()
    }

    @objc private func toggleSpotlight() {
        presentation.spotlightEnabled.toggle()
        syncInterface()
    }

    @objc private func toggleFade() {
        drawingView.fadeEnabled.toggle()
        syncInterface()
    }

    @objc private func beginHotKeyCapture() {
        capturingHotKey = true
        NSApp.activate(ignoringOtherApps: true)
        syncInterface()
    }

    @objc private func saveDrawing() {
        let savePanel = NSSavePanel()
        savePanel.title = "Export Drawing"
        savePanel.nameFieldStringValue = "screen-drawing.png"
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true

        guard savePanel.runModal() == .OK, let url = savePanel.url else { return }

        do {
            try drawingView.writePNG(to: url)
        } catch {
            presentWarning("Could not export drawing", error.localizedDescription)
        }
    }

    @objc private func chooseColorFromMenu(_ sender: NSMenuItem) {
        guard let color = sender.representedObject as? NSColor else { return }
        drawingView.strokeColor = color
        syncInterface()
    }

    @objc private func chooseWidthFromMenu(_ sender: NSMenuItem) {
        drawingView.strokeWidth = CGFloat(sender.tag)
        syncInterface()
    }

    @objc private func showColorPanel() {
        let panel = NSColorPanel.shared
        panel.mode = .wheel
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.color = drawingView.strokeColor
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelChanged(_:)))
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.orderFrontRegardless()
    }

    @objc private func colorPanelChanged(_ sender: NSColorPanel) {
        drawingView.strokeColor = sender.color
        syncInterface()
    }

    @objc private func toolControlChanged(_ sender: NSSegmentedControl) {
        drawingView.tool = DrawingTool(rawValue: sender.selectedSegment) ?? .pen
        syncInterface()
    }

    @objc private func selectPen() { setTool(.pen) }
    @objc private func selectHighlighter() { setTool(.highlighter) }
    @objc private func selectArrow() { setTool(.arrow) }
    @objc private func selectText() { setTool(.text) }
    @objc private func selectEraser() { setTool(.eraser) }

    private func setTool(_ tool: DrawingTool) {
        drawingView.tool = tool
        if tool == .highlighter, drawingView.strokeColor == .systemRed {
            drawingView.strokeColor = .systemYellow
        }
        syncInterface()
    }

    @objc private func colorControlChanged(_ sender: NSSegmentedControl) {
        guard paletteColors.indices.contains(sender.selectedSegment) else { return }
        drawingView.strokeColor = paletteColors[sender.selectedSegment].color
        syncInterface()
    }

    @objc private func widthControlChanged(_ sender: NSSegmentedControl) {
        guard paletteWidths.indices.contains(sender.selectedSegment) else { return }
        drawingView.strokeWidth = paletteWidths[sender.selectedSegment]
        syncInterface()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            presentWarning("Could not update Launch at Login", error.localizedDescription)
        }
        syncInterface()
    }

    private func setDrawingMode(_ enabled: Bool) {
        drawingMode = enabled

        if enabled {
            refreshOverlayGeometry()
            NSApp.activate(ignoringOtherApps: true)
            overlay.ignoresMouseEvents = false
            overlay.orderFrontRegardless()
            overlay.makeKey()
            overlay.makeFirstResponder(drawingView)
            presentation.refreshGeometry()
            showToolbar(nil)
        } else {
            overlay.orderOut(nil)
        }

        syncInterface()
    }

    // MARK: - Overlay

    private func createOverlay() {
        drawingView = DrawingView(frame: .zero)
        drawingView.autoresizingMask = [.width, .height]
        drawingView.onEscape = { [weak self] in
            self?.setDrawingMode(false)
        }
        drawingView.onStrokesChanged = { [weak self] in
            self?.syncInterface()
        }
        drawingView.onSnapFailed = { [weak self] in
            self?.flashSnapFailedStatus()
        }

        overlay = DrawingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlay.isOpaque = false
        overlay.backgroundColor = NSColor(white: 0, alpha: 0.01)
        overlay.hasShadow = false
        overlay.level = .screenSaver
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        overlay.hidesOnDeactivate = false
        overlay.acceptsMouseMovedEvents = true
        overlay.ignoresMouseEvents = false
        overlay.contentView = drawingView

        refreshOverlayGeometry()
        overlay.orderOut(nil)

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshOverlayGeometry()
            self?.positionToolbar()
            self?.presentation?.refreshGeometry()
        }
    }

    private func refreshOverlayGeometry() {
        guard let overlay, let drawingView else { return }
        guard let frame = Self.coveringFrame() else {
            NSApp.terminate(nil)
            return
        }

        overlay.setFrame(frame, display: true)
        drawingView.frame = overlay.contentView?.bounds ?? NSRect(origin: .zero, size: frame.size)
        drawingView.needsDisplay = true
    }

    private static func coveringFrame() -> NSRect? {
        let screens = NSScreen.screens
        guard let first = screens.first else { return nil }
        return screens.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    // MARK: - Toolbar

    private func createToolbar() {
        toggleButton = NSButton(title: "Draw", target: self, action: #selector(toggleDrawingMode))
        toggleButton.bezelStyle = .rounded
        toggleButton.image = BrandImage.toolbarPencil()
            ?? NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: nil)
        toggleButton.imagePosition = .imageLeading
        toggleButton.toolTip = "Start or stop drawing"

        toolControl = NSSegmentedControl(
            images: [
                NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Pen") ?? NSImage(),
                highlighterIcon(),
                NSImage(systemSymbolName: "arrow.up.right", accessibilityDescription: "Arrow") ?? NSImage(),
                NSImage(systemSymbolName: "textformat", accessibilityDescription: "Text") ?? NSImage(),
                NSImage(systemSymbolName: "eraser", accessibilityDescription: "Eraser") ?? NSImage()
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(toolControlChanged(_:))
        )
        toolControl.segmentStyle = .texturedRounded
        toolControl.setToolTip("Pen (P)", forSegment: 0)
        toolControl.setToolTip("Highlighter (H)", forSegment: 1)
        toolControl.setToolTip("Arrow (A)", forSegment: 2)
        toolControl.setToolTip("Text (T)", forSegment: 3)
        toolControl.setToolTip("Eraser (E)", forSegment: 4)

        colorControl = NSSegmentedControl(
            images: paletteColors.map { colorSwatch(for: $0.color) },
            trackingMode: .selectOne,
            target: self,
            action: #selector(colorControlChanged(_:))
        )
        colorControl.segmentStyle = .texturedRounded
        for (index, entry) in paletteColors.enumerated() {
            colorControl.setToolTip(entry.name, forSegment: index)
        }

        widthControl = NSSegmentedControl(
            images: paletteWidths.map { widthPreview(for: $0) },
            trackingMode: .selectOne,
            target: self,
            action: #selector(widthControlChanged(_:))
        )
        widthControl.segmentStyle = .texturedRounded
        for (index, width) in paletteWidths.enumerated() {
            widthControl.setToolTip("\(Int(width)) px", forSegment: index)
        }

        customColorButton = iconButton(
            symbol: "paintpalette",
            tooltip: "Custom colour — opens the colour wheel",
            action: #selector(showColorPanel)
        )

        snapButton = iconButton(
            symbol: "square.on.circle",
            tooltip: "Shape snapping — pause at the end of a stroke to clean it up",
            action: #selector(toggleShapeSnapping)
        )
        snapButton.setButtonType(.pushOnPushOff)

        haloButton = iconButton(
            symbol: "circle.circle",
            tooltip: "Cursor halo — a bubble that follows the pointer",
            action: #selector(toggleHalo)
        )
        haloButton.setButtonType(.pushOnPushOff)

        spotlightButton = iconButton(
            symbol: "flashlight.on.fill",
            tooltip: "Spotlight — dim the screen except around the pointer",
            action: #selector(toggleSpotlight)
        )
        spotlightButton.setButtonType(.pushOnPushOff)

        fadeButton = iconButton(
            symbol: "timer",
            tooltip: "Auto-fade strokes after a few seconds",
            action: #selector(toggleFade)
        )
        fadeButton.setButtonType(.pushOnPushOff)

        undoButton = iconButton(
            symbol: "arrow.uturn.backward",
            tooltip: "Undo last stroke (⌘Z)",
            action: #selector(undo)
        )
        clearButton = iconButton(
            symbol: "trash",
            tooltip: "Clear canvas (⌘⇧C)",
            action: #selector(clear)
        )
        exportButton = iconButton(
            symbol: "square.and.arrow.down",
            tooltip: "Export PNG (⌘⇧S)",
            action: #selector(saveDrawing)
        )
        let closeButton = iconButton(
            symbol: "xmark",
            tooltip: "Hide toolbar — Screen Draw stays in the menu bar",
            action: #selector(hideToolbar(_:))
        )

        let row = NSStackView(views: [
            toggleButton,
            divider(),
            toolControl,
            colorControl,
            customColorButton,
            widthControl,
            snapButton,
            haloButton,
            spotlightButton,
            fadeButton,
            divider(),
            undoButton,
            clearButton,
            exportButton,
            divider(),
            closeButton
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        row.translatesAutoresizingMaskIntoConstraints = false

        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        background.addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            row.topAnchor.constraint(equalTo: background.topAnchor),
            row.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])

        toolbar = ToolbarPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 720, height: 56)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        toolbar.isOpaque = false
        toolbar.backgroundColor = .clear
        // A native panel shadow follows the transparent rectangular window,
        // not the rounded visual-effect view, which creates visible edge fringes.
        toolbar.hasShadow = false
        toolbar.isFloatingPanel = true
        toolbar.hidesOnDeactivate = false
        toolbar.isReleasedWhenClosed = false
        toolbar.isMovableByWindowBackground = true
        toolbar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        toolbar.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        toolbar.contentView = background

        background.layoutSubtreeIfNeeded()
        let fitting = row.fittingSize
        toolbar.setContentSize(NSSize(width: max(360, fitting.width), height: max(48, fitting.height)))
        positionToolbar()
    }

    private func iconButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage(),
            target: self,
            action: action
        )
        button.bezelStyle = .texturedRounded
        button.toolTip = tooltip
        return button
    }

    private func divider() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return line
    }

    private func positionToolbar() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = toolbar.frame.size
        toolbar.setFrameOrigin(
            NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 28)
        )
    }

    // MARK: - Menus

    private func createMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "About Screen Draw",
            action: #selector(showAbout),
            keyEquivalent: ""
        ).target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Show Toolbar",
            action: #selector(showToolbar(_:)),
            keyEquivalent: "0"
        ).target = self
        appMenu.addItem(
            withTitle: "Hide Toolbar",
            action: #selector(hideToolbar(_:)),
            keyEquivalent: ""
        ).target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Screen Draw",
            action: #selector(quit),
            keyEquivalent: "q"
        ).target = self

        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = appMenu

        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem)
        NSApp.mainMenu = mainMenu
    }

    private func createStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.toolTip = "Screen Draw"
            button.setAccessibilityLabel("Screen Draw menu")
            button.title = "Draw"
            button.imagePosition = .imageLeading
            if let image = BrandImage.menuBarPencil() {
                button.image = image
            } else if let image = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Screen Draw") {
                image.isTemplate = true
                button.image = image
            }
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let showItem = NSMenuItem(title: "Show Toolbar", action: #selector(showToolbar(_:)), keyEquivalent: "")
        showItem.target = self
        showItem.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
        menu.addItem(showItem)

        let aboutItem = NSMenuItem(title: "About Screen Draw", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        aboutItem.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
        menu.addItem(aboutItem)
        menu.addItem(.separator())

        toggleItem = NSMenuItem(title: "Start Drawing", action: #selector(toggleDrawingMode), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.image = NSImage(systemSymbolName: "pencil.line", accessibilityDescription: nil)
        menu.addItem(toggleItem)

        penItem = menuTool("Pen", action: #selector(selectPen), symbol: "pencil.tip")
        highlighterItem = menuTool("Highlighter", action: #selector(selectHighlighter), symbol: "highlighter")
        highlighterItem.image = highlighterIcon()
        arrowItem = menuTool("Arrow", action: #selector(selectArrow), symbol: "arrow.up.right")
        textItem = menuTool("Text", action: #selector(selectText), symbol: "textformat")
        eraserItem = menuTool("Eraser", action: #selector(selectEraser), symbol: "eraser")
        menu.addItem(penItem)
        menu.addItem(highlighterItem)
        menu.addItem(arrowItem)
        menu.addItem(textItem)
        menu.addItem(eraserItem)

        snapItem = NSMenuItem(title: "Snap Shapes", action: #selector(toggleShapeSnapping), keyEquivalent: "")
        snapItem.target = self
        snapItem.image = NSImage(systemSymbolName: "square.on.circle", accessibilityDescription: nil)
        menu.addItem(snapItem)

        haloItem = NSMenuItem(title: "Cursor Halo", action: #selector(toggleHalo), keyEquivalent: "")
        haloItem.target = self
        haloItem.image = NSImage(systemSymbolName: "circle.circle", accessibilityDescription: nil)
        menu.addItem(haloItem)

        spotlightItem = NSMenuItem(title: "Spotlight", action: #selector(toggleSpotlight), keyEquivalent: "")
        spotlightItem.target = self
        spotlightItem.image = NSImage(systemSymbolName: "flashlight.on.fill", accessibilityDescription: nil)
        menu.addItem(spotlightItem)

        fadeItem = NSMenuItem(title: "Auto-Fade Strokes", action: #selector(toggleFade), keyEquivalent: "")
        fadeItem.target = self
        fadeItem.image = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)
        menu.addItem(fadeItem)

        shortcutItem = NSMenuItem(
            title: "Set Drawing Shortcut…",
            action: #selector(beginHotKeyCapture),
            keyEquivalent: ""
        )
        shortcutItem.target = self
        shortcutItem.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: nil)
        menu.addItem(shortcutItem)

        let undoItem = NSMenuItem(title: "Undo Last Stroke", action: #selector(undo), keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = [.command]
        undoItem.target = self
        undoItem.image = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
        menu.addItem(undoItem)

        let clearItem = NSMenuItem(title: "Clear Canvas", action: #selector(clear), keyEquivalent: "c")
        clearItem.keyEquivalentModifierMask = [.command, .shift]
        clearItem.target = self
        clearItem.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
        menu.addItem(clearItem)

        menu.addItem(.separator())

        colorMenu = NSMenu(title: "Color")
        colorMenu.autoenablesItems = false
        for entry in paletteColors {
            let item = NSMenuItem(
                title: entry.name,
                action: #selector(chooseColorFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = entry.color
            item.image = colorSwatch(for: entry.color)
            colorMenu.addItem(item)
        }
        colorMenu.addItem(.separator())
        let customColorItem = NSMenuItem(
            title: "Custom Color…",
            action: #selector(showColorPanel),
            keyEquivalent: ""
        )
        customColorItem.target = self
        customColorItem.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
        colorMenu.addItem(customColorItem)

        let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        colorItem.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        colorItem.submenu = colorMenu
        menu.addItem(colorItem)

        widthMenu = NSMenu(title: "Line Width")
        widthMenu.autoenablesItems = false
        for width in paletteWidths {
            let item = NSMenuItem(
                title: "\(Int(width)) px",
                action: #selector(chooseWidthFromMenu(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = Int(width)
            item.image = widthPreview(for: width)
            widthMenu.addItem(item)
        }
        let widthItem = NSMenuItem(title: "Line Width", action: nil, keyEquivalent: "")
        widthItem.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)
        widthItem.submenu = widthMenu
        menu.addItem(widthItem)

        menu.addItem(.separator())

        let saveItem = NSMenuItem(title: "Export PNG…", action: #selector(saveDrawing), keyEquivalent: "s")
        saveItem.keyEquivalentModifierMask = [.command, .shift]
        saveItem.target = self
        saveItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
        menu.addItem(saveItem)

        menu.addItem(.separator())

        launchAtLoginItem = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginItem.target = self
        launchAtLoginItem.image = NSImage(systemSymbolName: "arrow.clockwise.circle", accessibilityDescription: nil)
        menu.addItem(launchAtLoginItem)

        let quitItem = NSMenuItem(title: "Quit Screen Draw", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func menuTool(_ title: String, action: Selector, symbol: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    // MARK: - Input

    private func handleKey(_ event: NSEvent) -> Bool {
        if capturingHotKey {
            if event.keyCode == UInt16(kVK_Escape) {
                capturingHotKey = false
                syncInterface()
                return true
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard !flags.isEmpty else { return true }
            Preferences.hotkeyCode = UInt32(event.keyCode)
            Preferences.hotkeyCarbonModifiers = HotKey.carbonModifiers(from: flags)
            registerGlobalHotKeys()
            capturingHotKey = false
            syncInterface()
            return true
        }

        guard drawingMode else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == UInt16(kVK_Escape) {
            setDrawingMode(false)
            return true
        }
        if flags == [.command], event.charactersIgnoringModifiers == "z" {
            undo()
            return true
        }
        if flags == [.command, .shift], event.charactersIgnoringModifiers == "c" {
            clear()
            return true
        }
        if flags.isEmpty, let character = event.charactersIgnoringModifiers {
            switch character {
            case "p": selectPen(); return true
            case "h": selectHighlighter(); return true
            case "a": selectArrow(); return true
            case "t": selectText(); return true
            case "e": selectEraser(); return true
            default: break
            }
        }
        return false
    }

    private func installHotKeyHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handler: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }

            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )

            let appDelegate = Unmanaged<AppDelegate>
                .fromOpaque(userData)
                .takeUnretainedValue()
            if hotKeyID.id == 1 {
                appDelegate.toggleDrawingMode()
            } else if hotKeyID.id == 2 {
                appDelegate.toggleHalo()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    private func registerGlobalHotKeys() {
        if let drawingHotKey {
            UnregisterEventHotKey(drawingHotKey)
            self.drawingHotKey = nil
        }
        if let haloHotKey {
            UnregisterEventHotKey(haloHotKey)
            self.haloHotKey = nil
        }

        var drawingRef: EventHotKeyRef?
        RegisterEventHotKey(
            Preferences.hotkeyCode,
            Preferences.hotkeyCarbonModifiers,
            EventHotKeyID(signature: 0x53445257, id: 1),
            GetApplicationEventTarget(),
            0,
            &drawingRef
        )
        drawingHotKey = drawingRef

        var haloRef: EventHotKeyRef?
        RegisterEventHotKey(
            UInt32(kVK_ANSI_H),
            UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x53445257, id: 2),
            GetApplicationEventTarget(),
            0,
            &haloRef
        )
        haloHotKey = haloRef
    }

    // MARK: - State sync

    private func syncInterface() {
        let launchesAtLogin = SMAppService.mainApp.status == .enabled
        let snapping = drawingView.isShapeSnappingEnabled
        let hasStrokes = drawingView.hasStrokes
        let tool = drawingView.tool
        let halo = presentation.haloEnabled
        let spotlight = presentation.spotlightEnabled
        let fade = drawingView.fadeEnabled

        toggleItem?.title = drawingMode ? "Stop Drawing" : "Start Drawing"
        toggleItem?.image = NSImage(
            systemSymbolName: drawingMode ? "pencil.slash" : "pencil.line",
            accessibilityDescription: nil
        )
        snapItem?.state = snapping ? .on : .off
        haloItem?.state = halo ? .on : .off
        spotlightItem?.state = spotlight ? .on : .off
        fadeItem?.state = fade ? .on : .off
        penItem?.state = tool == .pen ? .on : .off
        highlighterItem?.state = tool == .highlighter ? .on : .off
        arrowItem?.state = tool == .arrow ? .on : .off
        textItem?.state = tool == .text ? .on : .off
        eraserItem?.state = tool == .eraser ? .on : .off
        launchAtLoginItem?.state = launchesAtLogin ? .on : .off
        shortcutItem?.title = capturingHotKey
            ? "Press the new shortcut…"
            : "Drawing Shortcut (\(Preferences.hotkeyDisplay))"

        toggleButton?.title = drawingMode ? "Stop" : "Draw"
        toggleButton?.toolTip = "Start or stop drawing (\(Preferences.hotkeyDisplay))"
        if drawingMode {
            toggleButton?.image = NSImage(
                systemSymbolName: "pencil.slash",
                accessibilityDescription: nil
            )
        } else {
            toggleButton?.image = BrandImage.toolbarPencil()
                ?? NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: nil)
        }
        snapButton?.state = snapping ? .on : .off
        snapButton?.isEnabled = tool == .pen || tool == .highlighter
        haloButton?.state = halo ? .on : .off
        spotlightButton?.state = spotlight ? .on : .off
        fadeButton?.state = fade ? .on : .off
        toolControl?.selectedSegment = tool.rawValue
        undoButton?.isEnabled = hasStrokes
        clearButton?.isEnabled = hasStrokes
        exportButton?.isEnabled = hasStrokes

        let paletteIndex = paletteColors.firstIndex { $0.color.isEqual(drawingView.strokeColor) }
        if let paletteIndex {
            colorControl?.selectedSegment = paletteIndex
        } else if let colorControl {
            for segment in 0..<colorControl.segmentCount {
                colorControl.setSelected(false, forSegment: segment)
            }
        }
        customColorButton?.image = colorSwatch(for: drawingView.strokeColor)
        customColorButton?.contentTintColor = paletteIndex == nil ? .controlAccentColor : nil
        if let index = paletteWidths.firstIndex(of: drawingView.strokeWidth) {
            widthControl?.selectedSegment = index
        }

        for item in colorMenu?.items ?? [] {
            guard let color = item.representedObject as? NSColor else { continue }
            item.state = color.isEqual(drawingView.strokeColor) ? .on : .off
        }
        for item in widthMenu?.items ?? [] {
            item.state = CGFloat(item.tag) == drawingView.strokeWidth ? .on : .off
        }

        if capturingHotKey {
            statusItem?.button?.title = "Press key"
        } else {
            statusItem?.button?.title = drawingMode ? "Drawing" : "Draw"
        }
    }

    private func flashSnapFailedStatus() {
        statusItem?.button?.title = "Couldn't snap"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            self?.syncInterface()
        }
    }

    private func presentWarning(_ message: String, _ information: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = information
        alert.runModal()
    }
}

private let appDelegate = AppDelegate()

let application = NSApplication.shared
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
