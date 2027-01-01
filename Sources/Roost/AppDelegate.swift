import AppKit
import RoostCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var main: MainWindowController?
    private lazy var preferences = Preferences()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Roost")
        let directory = ProcessInfo.processInfo.environment["ROOST_HOME"].map { URL(filePath: $0) } ?? support
        do {
            let library = try Library(directory: directory)
            let controller = MainWindowController(workspace: Workspace(library: library, dataDirectory: directory))
            main = controller
            controller.showWindow(nil)
            controller.focusGrid()
            NSApp.activate()
            if AccessGuide.takeSyncRequest() { controller.workspace.startSync() } else { syncIfStale() }
            #if DEBUG
            UITour.startIfRequested(controller)
            #endif
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { syncIfStale() }

    private func syncIfStale() {
        guard let workspace = main?.workspace, workspace.sync.problem == nil, let last = workspace.library.lastSync,
              Date.now.timeIntervalSince(last) > 30 * 60 else { return }
        workspace.startSync()
    }

    func applicationWillTerminate(_ notification: Notification) { main?.workspace.stopSync() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    @objc private func showPreferences() { preferences.showWindow(nil) }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        typealias Main = MainWindowController
        let menu = NSMenu()
        menu.addItem(submenu("Roost", [
            item("About Roost", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Settings…", #selector(showPreferences), ",", target: self), .separator(),
            item("Hide Roost", #selector(NSApplication.hide(_:)), "h"), item("Quit Roost", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        menu.addItem(submenu("File", [
            item("New Project…", #selector(Main.newProject), "n"), item("Sync with X", #selector(Main.syncNow), "r"), .separator(),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ]))
        menu.addItem(submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "Z"), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"), .separator(), item("Find", #selector(Main.find), "f"),
        ]))
        menu.addItem(submenu("Bookmark", [
            item("Read Later", #selector(Main.readLater), "d"), item("Save to Share…", #selector(Main.saveToShare), "S"),
            item("Add to Project…", #selector(Main.addToProject), "P"), item("Done", #selector(Main.markDone), "\r"), .separator(),
            item("Send…", #selector(Main.sendSelection)), item("Open on X", #selector(Main.openOnX), "o"),
        ]))
        menu.addItem(submenu("Go", [
            item("Go to…", #selector(Main.goTo), "k"), .separator(), item("Inbox", #selector(Main.showInbox), "1"), item("To Read", #selector(Main.showReading), "2"),
            item("To Share", #selector(Main.showSharing), "3"), item("All Bookmarks", #selector(Main.showAll), "4"),
        ]))
        menu.addItem(submenu("View", [
            item("Triage Inbox", #selector(Main.toggleTriage), "t"), .separator(),
            item("Cards", #selector(Main.showCards), "1", [.command, .option]), item("List", #selector(Main.showList), "2", [.command, .option]), .separator(),
            item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]),
            item("Toggle Details", #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]),
        ]))
        let window = submenu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Zoom", #selector(NSWindow.performZoom(_:)))])
        menu.addItem(window)
        NSApp.windowsMenu = window.submenu
        menu.addItem(submenu("Help", [item("Keyboard Shortcuts", #selector(Main.showShortcuts))]))
        return menu
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let holder = NSMenuItem()
        holder.submenu = NSMenu(title: title)
        items.forEach { holder.submenu?.addItem($0) }
        return holder
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }
}
