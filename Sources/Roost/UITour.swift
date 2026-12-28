#if DEBUG
import AppKit

/// Drives the app with synthetic input and saves screenshots, for checking the UI without touching the real keyboard.
/// ROOST_TOUR is a space-separated list: `wait:2 key:j text:abc shot:/path.png sync quit`.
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
                case "shot": shoot(controller, to: value)
                case "size":
                    let size = value.split(separator: "x").compactMap { Double($0) }
                    controller.window?.setContentSize(NSSize(width: size[0], height: size[1]))
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                case "sync":
                    controller.workspace.startSync()
                    while controller.workspace.sync.isRunning { try? await Task.sleep(for: .seconds(0.3)) }
                    log("sync finished: \(controller.workspace.library.bookmarks.count) bookmarks, problem: \(controller.workspace.sync.problem ?? "none")")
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

    private static func shoot(_ controller: MainWindowController, to path: String) {
        guard let window = controller.window else { return }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
        try? process.run()
        process.waitUntilExit()
    }
}
#endif
