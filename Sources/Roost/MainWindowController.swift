import AppKit
import RoostCore

private extension NSToolbarItem.Identifier {
    static let triage = Self("triage"), style = Self("style"), search = Self("search")
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate, NSMenuItemValidation {
    let workspace: Workspace
    private let grid: GridController
    private let detail: DetailController
    private let split = NSSplitViewController()
    private var actions: BookmarkActions!
    private var triage: TriageController?
    private var lightbox: Lightbox?
    private var keyMonitor: Any?
    private let toast = Toast()
    private let searchItem = NSSearchToolbarItem(itemIdentifier: .search)
    private let styleControl = NSSegmentedControl(images: [.symbol("square.grid.2x2"), .symbol("list.bullet")], trackingMode: .selectOne, target: nil, action: nil)

    init(workspace: Workspace) {
        self.workspace = workspace
        grid = GridController(workspace: workspace)
        detail = DetailController(workspace: workspace)
        let sidebar = SidebarController(workspace: workspace)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 860),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        actions = BookmarkActions(workspace: workspace, window: window)
        grid.actions = actions
        detail.actions = actions
        sidebar.actions = actions
        detail.onOpenImage = { [weak self] in self?.openImage($0) }
        workspace.showToast = { [weak self] message, canUndo in self?.showToast(message, canUndo) }

        workspace.askForAccess = { [weak self] in self?.askForAccess($0) }

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 320
        let gridItem = NSSplitViewItem(viewController: grid)
        gridItem.minimumThickness = 440
        let detailItem = NSSplitViewItem(inspectorWithViewController: detail)
        detailItem.minimumThickness = 350
        detailItem.maximumThickness = 640
        [sidebarItem, gridItem, detailItem].forEach(split.addSplitViewItem)
        split.splitView.autosaveName = "MainSplit"

        window.contentViewController = split
        window.setContentSize(NSSize(width: 1380, height: 860))
        window.minSize = NSSize(width: 1020, height: 560)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Main")
        let toolbar = NSToolbar(identifier: "Main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        NotificationCenter.default.addObserver(self, selector: #selector(updateTitle), name: Workspace.resultsChanged, object: workspace)
        updateTitle()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func focusGrid() { window?.makeFirstResponder(grid.collectionView) }
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { workspace.undoManager }

    @objc private func updateTitle() {
        window?.title = workspace.title(of: workspace.scope)
        let count = workspace.results.count
        window?.subtitle = count == 1 ? "1 bookmark" : "\(count.formatted()) bookmarks"
        if searchItem.searchField.stringValue != workspace.search { searchItem.searchField.stringValue = workspace.search }
        window?.toolbar?.validateVisibleItems()
    }

    // MARK: Keyboard

    private static let keyNames: [UInt16: String] = [123: "left", 124: "right", 125: "down", 126: "up", 53: "escape", 36: "return"]

    /// Single-key shortcuts, active whenever no text is being edited.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === window, window?.attachedSheet == nil, !Palette.isOpen else { return false }
        if let lightbox {
            lightbox.removeFromSuperview()
            self.lightbox = nil
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if let editor = window?.firstResponder as? NSTextView, editor.isEditable || editor.isFieldEditor { return false }
        let shift = event.modifierFlags.contains(.shift)
        guard let key = Self.keyNames[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased() else { return false }
        if key == "z" {
            shift ? workspace.undoManager.redo() : workspace.undoManager.undo()
            return true
        }
        if key == "?" || (key == "/" && shift) {
            showShortcuts(nil)
            return true
        }
        if let triage { return triage.handle(key) }

        let ids = workspace.selection
        let isSidebarFocused = window?.firstResponder is NSOutlineView
        switch key {
        case "up", "down", "left", "right":
            if isSidebarFocused { return false }
            let directions: [String: Masonry.Direction] = ["up": .up, "down": .down, "left": .left, "right": .right]
            grid.move(directions[key]!, extending: shift)
        case "j": grid.step(by: 1, extending: shift)
        case "k": grid.step(by: -1, extending: shift)
        case "r": actions.perform(.read, on: ids)
        case "s": shift ? sendSelection(nil) : actions.perform(.share, on: ids)
        case "p": actions.perform(.project, on: ids)
        case "e": actions.perform(.finish, on: ids)
        case "n": detail.focusNote()
        case "o", "return": workspace.open(ids)
        case "l": workspace.openLink(ids)
        case " ", "v": detail.playMedia()
        case "t": toggleTriage(nil)
        case "/": window?.makeFirstResponder(searchItem.searchField)
        case "escape": workspace.selection = []
        default: return false
        }
        return true
    }

    // MARK: Menu commands

    @objc func syncNow(_ sender: Any?) { workspace.startSync() }
    @objc func newProject(_ sender: Any?) { actions.createProject() }
    @objc func goTo(_ sender: Any?) { actions.goTo() }
    @objc func find(_ sender: Any?) { window?.makeFirstResponder(searchItem.searchField) }
    @objc func copy(_ sender: Any?) { workspace.copyLinks(workspace.selection) }
    @objc func readLater(_ sender: Any?) { actions.perform(.read, on: workspace.selection) }
    @objc func saveToShare(_ sender: Any?) { actions.perform(.share, on: workspace.selection) }
    @objc func addToProject(_ sender: Any?) { actions.perform(.project, on: workspace.selection) }
    @objc func markDone(_ sender: Any?) { actions.perform(.finish, on: workspace.selection) }
    @objc func openOnX(_ sender: Any?) { workspace.open(workspace.selection) }
    @objc func sendSelection(_ sender: Any?) { actions.send(workspace.selection, from: grid.view) }
    @objc func showInbox(_ sender: Any?) { workspace.scope = .inbox }
    @objc func showReading(_ sender: Any?) { workspace.scope = .reading }
    @objc func showSharing(_ sender: Any?) { workspace.scope = .sharing }
    @objc func showAll(_ sender: Any?) { workspace.scope = .all }
    @objc func showCards(_ sender: Any?) { setStyle(.cards) }
    @objc func showList(_ sender: Any?) { setStyle(.list) }
    @objc private func styleClicked() { setStyle(CardStyle(rawValue: styleControl.selectedSegment) ?? .cards) }

    private func setStyle(_ style: CardStyle) {
        styleControl.selectedSegment = style.rawValue
        workspace.style = style
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let needsSelection: [Selector] = [#selector(copy(_:)), #selector(readLater), #selector(saveToShare), #selector(addToProject),
                                          #selector(markDone), #selector(openOnX), #selector(sendSelection)]
        return !needsSelection.contains(item.action!) || (!workspace.selection.isEmpty && triage == nil)
    }

    @objc func showShortcuts(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Keyboard Shortcuts"
        let rows = [("J  K  or arrows", "Move (hold ⇧ to select more)"), ("R", "Read later"), ("S", "Save to share, optionally for someone"), ("⇧S", "Send now"),
                    ("P", "Add to project"), ("E", "Done"), ("N", "Write a note"), ("O  or Return", "Open on X"), ("L", "Open the link"),
                    ("Space", "Play video or enlarge picture"), ("Z", "Undo (⇧Z to redo)"), ("T", "Triage the Inbox one by one"), ("/", "Search"), ("⌘K", "Go to a list, project or person")]
        let grid = NSGridView(views: rows.map { [NSTextField.label($0, weight: .semibold), NSTextField.label($1, color: .secondaryLabelColor)] })
        grid.column(at: 0).xPlacement = .trailing
        grid.columnSpacing = 14
        grid.rowSpacing = 6
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        alert.informativeText = "In search, try from:name, has:video, has:link, has:note or is:long."
        alert.beginSheetModal(for: window)
    }

    /// Choosing a folder in an open panel is how macOS lets someone give an app that folder and nothing else.
    private func askForAccess(_ reason: String) {
        Task {
            let profile = Preferences.chromeProfile
            let closed = await Task.detached { ProtectedFolder.firstClosed(chromeProfile: profile) }.value
            guard let closed else { return }
            let canShowDialog = await FileDialogs.areResponding()
            guard let window, window.attachedSheet == nil else { return }
            guard canShowDialog else { return await explainStuckDialogs(for: closed, in: window) }
            let panel = NSOpenPanel()
            panel.directoryURL = closed.url
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.showsHiddenFiles = true
            panel.prompt = "Allow"
            panel.message = "Click Allow to let Roost read your X login from this \(closed.browser) folder."
            guard await panel.beginSheetModal(for: window) == .OK else { return }
            if await Task.detached(operation: { closed.isClosed }).value {
                AccessGuide.present(for: closed)
            } else {
                workspace.startSync()
            }
        }
    }

    private func explainStuckDialogs(for folder: ProtectedFolder, in window: NSWindow) async {
        let alert = NSAlert()
        alert.messageText = "macOS can’t open file dialogs right now"
        alert.informativeText = "Roost needs one to ask for your \(folder.browser) folder. A network or cloud drive that stopped answering can cause this. Reconnect it or restart your Mac, then sync again."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Try System Settings")
        if await alert.beginSheetModal(for: window) == .alertSecondButtonReturn { AccessGuide.present(for: folder) }
    }

    // MARK: Triage

    @objc func toggleTriage(_ sender: Any?) {
        if let triage {
            triage.view.removeFromSuperview()
            triage.removeFromParent()
            self.triage = nil
            focusGrid()
            return
        }
        let controller = TriageController(workspace: workspace)
        controller.actions = actions
        controller.onClose = { [weak self] in self?.toggleTriage(nil) }
        controller.onOpenImage = { [weak self] in self?.openImage($0) }
        split.addChild(controller)
        split.view.pin(controller.view)
        triage = controller
        window?.makeFirstResponder(nil)
        toast.removeFromSuperview()
    }

    private func openImage(_ url: URL) {
        let box = Lightbox(url)
        lightbox = box
        split.view.pin(box)
    }

    private func showToast(_ message: String, _ canUndo: Bool) {
        toast.show(message, in: split.view, undo: canUndo ? { [workspace] in workspace.undoManager.undo() } : nil)
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .triage, .style, .search, .inspectorTrackingSeparator, .flexibleSpace, .toggleInspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case .triage:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Triage"
            item.title = "Triage"
            item.isBordered = true
            item.image = .symbol("rectangle.stack")
            item.toolTip = "Go through the Inbox one by one (T)"
            item.target = self
            item.action = #selector(toggleTriage)
            return item
        case .style:
            styleControl.target = self
            styleControl.action = #selector(styleClicked)
            styleControl.selectedSegment = workspace.style.rawValue
            styleControl.setToolTip("Cards (⌘⌥1)", forSegment: 0)
            styleControl.setToolTip("List (⌘⌥2)", forSegment: 1)
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "Layout"
            item.view = styleControl
            return item
        case .search:
            searchItem.searchField.delegate = self
            searchItem.searchField.placeholderString = "Search"
            searchItem.preferredWidthForSearchField = 220
            return searchItem
        default: return nil
        }
    }

    func controlTextDidChange(_ notification: Notification) { workspace.search = searchItem.searchField.stringValue }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(insertNewline) || selector == #selector(moveDown) else { return false }
        focusGrid()
        if workspace.selection.isEmpty { grid.step(by: 0) }
        return true
    }
}

final class Toast: NSView {
    private var hideTimer: Timer?

    func show(_ message: String, in host: NSView, undo: (() -> Void)?) {
        hideTimer?.invalidate()
        removeFromSuperview()
        subviews.forEach { $0.removeFromSuperview() }
        let background = NSVisualEffectView()
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 19
        background.layer?.masksToBounds = true
        let label = NSTextField.label(message, weight: .medium)
        var views: [NSView] = [label]
        if let undo {
            let button = CallbackButton(symbol: "arrow.uturn.backward", title: "Undo", help: "Undo (Z)") { [weak self] _ in
                undo()
                self?.removeFromSuperview()
            }
            button.isBordered = false
            button.contentTintColor = .controlAccentColor
            views.append(button)
        }
        let stack = NSStackView(views: views)
        stack.spacing = 14
        background.pin(stack, insets: NSEdgeInsets(top: 10, left: 18, bottom: 10, right: 18))
        pin(background)
        translatesAutoresizingMaskIntoConstraints = false
        alphaValue = 1
        host.addSubview(self)
        NSLayoutConstraint.activate([
            centerXAnchor.constraint(equalTo: host.centerXAnchor),
            bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -84),
            widthAnchor.constraint(lessThanOrEqualTo: host.widthAnchor, constant: -80),
        ])
        hideTimer = .scheduledTimer(withTimeInterval: 3.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeFromSuperview() }
        }
    }
}
