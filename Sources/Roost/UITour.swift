#if DEBUG
import AppKit
import RoostCore

/// Drives the app with synthetic input and saves screenshots, for checking the UI without touching the real keyboard.
/// ROOST_TOUR is a space-separated list: `front wait:2 key:j text:abc shot:/path.png sync settings:/path.png guide:/path.png dropped:/path.png quit`.
@MainActor
enum UITour {
    private static let codes: [String: UInt16] = ["left": 123, "right": 124, "down": 125, "up": 126, "escape": 53, "return": 36]

    static func startIfRequested(_ controller: MainWindowController) {
        guard let script = ProcessInfo.processInfo.environment["ROOST_TOUR"] else { return }
        Task {
            for step in script.split(separator: " ").map(String.init) {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                let value = parts.count > 1 ? parts[1] : ""
                switch parts[0] {
                case "wait": try? await Task.sleep(for: .seconds(Double(value) ?? 1))
                case "key": press(value)
                case "text": value.forEach { press(String($0)) }
                case "shot": shoot(controller.window, to: value)
                case "guide":
                    if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet) }
                    AccessGuide.present(for: ProtectedFolder(browser: "Chrome", url: URL(filePath: "/"), loginFile: URL(filePath: "/missing")))
                    try? await Task.sleep(for: .seconds(4))
                    let guide = NSApp.windows.first { $0 is AccessGuide && $0.isVisible }
                    log("guide visible: \(guide?.isVisible ?? false), frame: \(guide?.frame ?? .zero)")
                    shoot(guide, to: value)
                case "dropped":
                    AccessGuide.previewReopening()
                    try? await Task.sleep(for: .seconds(0.5))
                    shoot(NSApp.windows.first { $0 is AccessGuide && $0.isVisible }, to: value)
                case "settings":
                    NSApp.sendAction(Selector(("showPreferences")), to: nil, from: nil)
                    try? await Task.sleep(for: .seconds(0.5))
                    shoot(NSApp.windows.first { $0.windowController is Preferences }, to: value)
                case "size":
                    let size = value.split(separator: "x").compactMap { Double($0) }
                    controller.window?.setContentSize(NSSize(width: size[0], height: size[1]))
                case "front": NSApp.activate(ignoringOtherApps: true)
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                case "sync":
                    controller.workspace.startSync()
                    while controller.workspace.sync.isRunning { try? await Task.sleep(for: .seconds(0.3)) }
                    log("sync finished: \(controller.workspace.library.bookmarks.count) bookmarks, problem: \(controller.workspace.sync.problem ?? "none")")
                    try? await Task.sleep(for: .seconds(8))
                    log("sheet: \(controller.window?.attachedSheet.map { "\(type(of: $0))" } ?? "none")")
                case "log":
                    let workspace = controller.workspace
                    log("\(workspace.title(of: workspace.scope)): \(workspace.results.count) shown, \(workspace.selection.count) selected, inbox \(workspace.library.count(in: .inbox)), read \(workspace.library.count(in: .reading)), share \(workspace.library.count(in: .sharing)), done \(workspace.library.count(in: .finished))")
                case "share": controller.showSharing(nil)
                case "all": controller.showAll(nil)
                case "list": controller.showList(nil)
                case "cards": controller.showCards(nil)
                case "bench": bench(controller)
                case "quit":
                    if let window = controller.window, let sheet = window.attachedSheet { window.endSheet(sheet) }
                    NSApp.terminate(nil)
                default: log("unknown step \(step)")
                }
                try? await Task.sleep(for: .seconds(0.25))
            }
        }
    }

    private static func bench(_ controller: MainWindowController) {
        let workspace = controller.workspace, window = controller.window!
        func time(_ name: String, _ body: () -> Void) {
            let clock = ContinuousClock()
            let runs = (0..<5).map { _ in clock.measure { body(); window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded() } }.sorted()
            log("\(name): median \(runs[2].formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1))))")
        }
        workspace.scope = .all
        let id = workspace.results[5].id
        time("file one bookmark") { workspace.toggleReading([id]) }
        time("switch list twice") { workspace.scope = .inbox; workspace.scope = .all }
        time("search") { workspace.search = "video"; workspace.search = "" }
        var width = 1380.0
        time("resize step") { width -= 6; window.setContentSize(NSSize(width: width, height: 860)) }
        time("select") { workspace.selection = [workspace.results.randomElement()!.id] }
    }

    private static func log(_ message: String) { FileHandle.standardError.write(Data("[tour] \(message)\n".utf8)) }

    private static func press(_ name: String) {
        let window = NSApp.windows.first { $0 is Palette && $0.isVisible } ?? NSApp.mainWindow ?? NSApp.windows[0]
        let characters = codes[name] == nil ? (name == "space" ? " " : name) : (name == "return" ? "\r" : name == "escape" ? "\u{1b}" : "\u{F700}")
        let isUpper = name.count == 1 && name != name.lowercased()
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: isUpper ? .shift : [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: codes[name] ?? 0) else { return }
        NSApp.sendEvent(event)
    }

    /// The SDK hides this function, but it is the one capture call that needs no Screen Recording permission for the app's own windows.
    private static func capture(_ window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, CGWindowListOption.RawValue, CGWindowID, CGWindowImageOption.RawValue) -> Unmanaged<CGImage>?
        let allLoadedImages = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(allLoadedImages, "CGWindowListCreateImage") else { return nil }
        let options: CGWindowImageOption = [.boundsIgnoreFraming, .bestResolution]
        return unsafeBitCast(symbol, to: Capture.self)(.null, CGWindowListOption.optionIncludingWindow.rawValue, CGWindowID(window.windowNumber), options.rawValue)?.takeRetainedValue()
    }

    private static func shoot(_ window: NSWindow?, to path: String) {
        guard let window else { return }
        let scale = window.backingScaleFactor
        let palettes = NSApp.windows.filter { $0 is Palette && $0.isVisible }
        guard let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(window.frame.width * scale), pixelsHigh: Int(window.frame.height * scale), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: canvas)?.cgContext else { return }
        for layer in [window] + palettes {
            guard let image = capture(layer) else { return log("could not capture \(path)") }
            let offset = CGPoint(x: (layer.frame.minX - window.frame.minX) * scale, y: (layer.frame.minY - window.frame.minY) * scale)
            if layer !== window { context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 34 * scale, color: NSColor.black.withAlphaComponent(0.4).cgColor) }
            context.draw(image, in: CGRect(origin: offset, size: CGSize(width: image.width, height: image.height)))
        }
        try? canvas.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }
}
#endif
