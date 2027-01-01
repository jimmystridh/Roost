import AppKit
import RoostCore

/// Floats below the Files & Folders list in System Settings and says what to do there, until Roost can read the folder.
/// The list can't be dropped on since macOS 27, but Roost is in it from its first attempt to read the folder.
@MainActor
final class AccessGuide: NSPanel {
    private enum Step { case allow, reopen }

    private static let settingsID = "com.apple.systempreferences"
    private static let settingsSidebarWidth: CGFloat = 225
    private static let syncAfterReopeningKey = "syncAfterReopening"
    private static var current: AccessGuide?

    private let folder: ProtectedFolder
    private let icon = NSImageView(image: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
    private let arrow = NSImageView(image: .symbol("arrow.up", size: 20, weight: .bold, color: .controlAccentColor))
    private let heading = NSTextField.label("", size: 15, weight: .semibold)
    private let detail = NSTextField.label("", size: 12, color: .secondaryLabelColor, lines: 2)
    private lazy var reopenButton = CallbackButton(symbol: "arrow.clockwise", title: "Reopen Roost") { _ in Self.reopen() }
    private var follower: Timer?
    private var permissionCheck: Task<Void, Never>?
    private var hasSeenSettings = false

    static func present(for folder: ProtectedFolder) {
        current?.dismiss()
        let guide = AccessGuide(for: folder)
        current = guide
        UserDefaults.standard.set(true, forKey: syncAfterReopeningKey)
        Task {
            await quitSettings()
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
            guide.start()
        }
    }

    /// True once after the guide was used, so the sync that needed access runs without being asked for again.
    static func takeSyncRequest() -> Bool {
        defer { UserDefaults.standard.removeObject(forKey: syncAfterReopeningKey) }
        return UserDefaults.standard.bool(forKey: syncAfterReopeningKey)
    }

    private init(for folder: ProtectedFolder) {
        self.folder = folder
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
        icon.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 60), icon.heightAnchor.constraint(equalToConstant: 60)])
        let row = NSStackView()
        row.setViews([icon, arrow, text], in: .leading)
        row.setViews([reopenButton, close], in: .trailing)
        row.spacing = 12
        content.pin(row, insets: NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 16))

        show(.allow)
    }

    private func show(_ step: Step) {
        switch step {
        case .allow:
            heading.stringValue = "Find Roost in the list above"
            detail.stringValue = "Open its details and allow the \(folder.browser) folder."
        case .reopen:
            heading.stringValue = "Roost has access"
            detail.stringValue = "Reopen Roost to start syncing."
        }
        arrow.isHidden = step == .reopen
        reopenButton.isHidden = step == .allow
    }

    private func start() {
        guard Self.current === self else { return }
        let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
        RunLoop.main.add(timer, forMode: .common)
        follower = timer
        permissionCheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                if await hasAccess() {
                    show(.reopen)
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
    static func previewReopening() { current?.show(.reopen) }
    #endif

    // MARK: Following System Settings

    private func follow() {
        guard let settings = settingsFrame(), !isOtherAppInFront else {
            if isVisible { orderOut(nil) }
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

    /// System Settings can be left unresponsive by a file picker that never opened, so the guide starts with a fresh one.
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

    /// A running app can keep the answer it got at first, so a new process asks on its behalf.
    private func hasAccess() async -> Bool { await Self.run("/usr/bin/head", "-c", "1", folder.loginFile.path) }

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

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
