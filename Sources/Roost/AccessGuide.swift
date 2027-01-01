import AppKit
import RoostCore

/// Floats below the Full Disk Access list in System Settings, with Roost's icon ready to drag into it.
@MainActor
final class AccessGuide: NSPanel {
    private enum Step { case drag, reopen(isConfirmed: Bool) }

    private static let settingsID = "com.apple.systempreferences"
    private static let settingsSidebarWidth: CGFloat = 225
    private static let syncAfterReopeningKey = "syncAfterReopening"
    private static var current: AccessGuide?

    private let tile = DraggableApp()
    private let arrow = NSImageView(image: .symbol("arrow.up", size: 20, weight: .bold, color: .controlAccentColor))
    private let heading = NSTextField.label("", size: 15, weight: .semibold)
    private let detail = NSTextField.label("", size: 12, color: .secondaryLabelColor, lines: 2)
    private lazy var reopenButton = CallbackButton(symbol: "arrow.clockwise", title: "Reopen Roost") { _ in Self.reopen() }
    private var follower: Timer?
    private var permissionCheck: Task<Void, Never>?
    private var hasSeenSettings = false

    static func present() {
        current?.dismiss()
        let guide = AccessGuide()
        current = guide
        UserDefaults.standard.set(true, forKey: syncAfterReopeningKey)
        Task {
            await quitSettings()
            await forgetPermissionOfEarlierBuild()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            guide.start()
        }
    }

    /// True once after the guide was used, so the sync that needed access runs without being asked for again.
    static func takeSyncRequest() -> Bool {
        defer { UserDefaults.standard.removeObject(forKey: syncAfterReopeningKey) }
        return UserDefaults.standard.bool(forKey: syncAfterReopeningKey)
    }

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 500, height: 88), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 20
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        let content = NSView()
        content.pin(background)
        contentView = content

        let text = NSStackView(views: [heading, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let close = CallbackButton(symbol: "xmark", help: "Close guide") { [weak self] _ in self?.dismiss() }
        close.contentTintColor = .tertiaryLabelColor
        arrow.wantsLayer = true
        let row = NSStackView()
        row.setViews([tile, arrow, text], in: .leading)
        row.setViews([reopenButton, close], in: .trailing)
        row.spacing = 12
        content.pin(row, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 16))

        tile.onDragChange = { [weak self] in self?.ignoresMouseEvents = $0 }
        tile.onDrop = { [weak self] point in
            guard let self, let settings = settingsFrame(), settings.contains(point) else { return }
            show(.reopen(isConfirmed: false))
        }
        show(.drag)
    }

    private func show(_ step: Step) {
        switch step {
        case .drag:
            heading.stringValue = "Drag Roost into the list above"
            detail.stringValue = "Roost only uses this access to find your X login."
        case .reopen(let isConfirmed):
            heading.stringValue = isConfirmed ? "Roost has access" : "Almost done"
            detail.stringValue = isConfirmed ? "Reopen Roost to start syncing." : "Check that Roost is switched on, then reopen it to start syncing."
        }
        if case .drag = step { arrow.isHidden = false } else { arrow.isHidden = true }
        reopenButton.isHidden = !arrow.isHidden
    }

    private func start() {
        guard Self.current === self else { return }
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(timer, forMode: .common)
        follower = timer
        permissionCheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                if await Self.hasAccess() {
                    self?.show(.reopen(isConfirmed: true))
                    return
                }
            }
        }
    }

    func dismiss() {
        follower?.invalidate()
        permissionCheck?.cancel()
        orderOut(nil)
        if Self.current === self { Self.current = nil }
    }

    #if DEBUG
    static func previewReopening() { current?.show(.reopen(isConfirmed: false)) }
    #endif

    // MARK: Following System Settings

    private func follow() {
        guard let settings = settingsFrame(), !isOtherAppInFront else {
            if isVisible, !tile.isDragging { orderOut(nil) }
            if hasSeenSettings, NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).isEmpty { dismiss() }
            return
        }
        hasSeenSettings = true
        let screen = NSScreen.screens.max { $0.frame.intersection(settings).area < $1.frame.intersection(settings).area } ?? NSScreen.screens[0]
        let origin = Docking.origin(of: frame.size, below: settings, sidebar: Self.settingsSidebarWidth, gap: 8, within: screen.visibleFrame)
        if frame.origin != origin { setFrameOrigin(origin) }
        if !isVisible { appear() }
    }

    private func appear() {
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.25
            animator().alphaValue = 1
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let nudge = CABasicAnimation(keyPath: "transform.translation.y")
        nudge.fromValue = -3
        nudge.toValue = 4
        nudge.duration = 0.6
        nudge.autoreverses = true
        nudge.repeatCount = .infinity
        nudge.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        arrow.layer?.add(nudge, forKey: "nudge")
    }

    private var isOtherAppInFront: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular else { return false }
        return app.bundleIdentifier != Self.settingsID && app != .current
    }

    private func settingsFrame() -> CGRect? {
        let processes = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).map(\.processIdentifier))
        guard !processes.isEmpty, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard let owner = window[kCGWindowOwnerPID] as? pid_t, processes.contains(owner), window[kCGWindowLayer] as? Int == 0,
                  let bounds = window[kCGWindowBounds] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        return frames.max { $0.area < $1.area }.map { Docking.flipped($0, primaryScreenHeight: primary.frame.height) }
    }

    /// The privacy list stops accepting drops for good if its file picker ever fails to open, so the guide starts with a fresh one.
    private static func quitSettings() async {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID)
        func waitForExit() async {
            for _ in 0..<30 where running.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
        }
        running.forEach { $0.terminate() }
        await waitForExit()
        running.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
        await waitForExit()
    }

    // MARK: Permission

    /// macOS ties the permission to one build. An entry left by another build looks switched on but does nothing, and blocks adding this one.
    private static func forgetPermissionOfEarlierBuild() async {
        guard let identifier = Bundle.main.bundleIdentifier, await !hasAccess() else { return }
        _ = await run("/usr/bin/tccutil", "reset", "SystemPolicyAllFiles", identifier)
    }

    /// A running app keeps the answer it got at first, so a new process asks on its behalf.
    private static func hasAccess() async -> Bool {
        let protected = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/com.apple.TCC/TCC.db")
        return await run("/usr/bin/head", "-c", "1", protected.path)
    }

    private static func run(_ tool: String, _ arguments: String...) async -> Bool {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(filePath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
    }

    private static func reopen() {
        let helper = Process()
        helper.executableURL = URL(filePath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; open \"$2\"", "sh",
                            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        guard (try? helper.run()) != nil else { return }
        NSApp.terminate(nil)
    }
}

/// Roost's icon, which drags as the app itself.
private final class DraggableApp: NSView, NSDraggingSource {
    var onDrop: (NSPoint) -> Void = { _ in }
    var onDragChange: (Bool) -> Void = { _ in }
    private(set) var isDragging = false { didSet { onDragChange(isDragging) } }
    private let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.unregisterDraggedTypes()
        pin(icon, insets: NSEdgeInsets(top: 5, left: 5, bottom: 5, right: 5))
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 68), heightAnchor.constraint(equalToConstant: 68)])
        toolTip = "Drag into the list above"
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Roost app. Drag into the Full Disk Access list, or use the add button there.")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Theme.well.cgColor }
    }

    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging else { return }
        isDragging = true
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(icon.frame, contents: icon.image)
        beginDraggingSession(with: [item], event: event, source: self)
        icon.animator().alphaValue = 0.25
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        icon.animator().alphaValue = 1
        if !operation.isEmpty { onDrop(screenPoint) }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
