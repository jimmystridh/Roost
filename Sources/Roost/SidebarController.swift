import AppKit
import RoostCore

final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    final class Node: NSObject {
        let title: String
        let scope: Scope?
        let icon: NSImage?
        var children: [Node]

        init(_ title: String, scope: Scope? = nil, icon: NSImage? = nil, children: [Node] = []) {
            self.title = title
            self.scope = scope
            self.icon = icon
            self.children = children
        }
    }

    var actions: BookmarkActions!
    private let workspace: Workspace
    private let outline = NSOutlineView()
    private let status = NSTextField.label("", size: 11, color: .secondaryLabelColor, lines: 6)
    private let spinner = NSProgressIndicator()
    private lazy var syncButton = CallbackButton(symbol: "arrow.clockwise", help: "Sync now (⌘R)") { [weak self] _ in self?.workspace.startSync() }
    private var roots: [Node] = []
    private var counts: [Scope: Int] = [:]
    private var isReloading = false

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        let column = NSTableColumn(identifier: .init("main"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.dataSource = self
        outline.delegate = self
        outline.registerForDraggedTypes([.bookmarkID])
        outline.setAccessibilityLabel("Lists")
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let footer = NSStackView(views: [status, spinner, syncButton])
        footer.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 12, right: 12)
        status.setContentHuggingPriority(.init(1), for: .horizontal)
        for child in [scroll, footer] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
            child.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            child.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reload), name: Library.didChange, object: workspace.library)
        center.addObserver(self, selector: #selector(selectCurrent), name: Workspace.resultsChanged, object: workspace)
        center.addObserver(self, selector: #selector(updateStatus), name: Workspace.syncChanged, object: workspace)
        reload()
        updateStatus()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        status.preferredMaxLayoutWidth = view.bounds.width - 60
    }

    @objc private func reload() {
        let library = workspace.library
        counts = [:]
        for bookmark in library.bookmarks {
            let state = library.curation(bookmark.id)
            if state.isInbox { counts[.inbox, default: 0] += 1 }
            if state.reading == .queued { counts[.reading, default: 0] += 1 }
            if state.sharing == .queued {
                counts[.sharing, default: 0] += 1
                state.people.forEach { counts[.person($0), default: 0] += 1 }
            }
            state.projects.forEach { counts[.project($0), default: 0] += 1 }
        }
        let people = library.people.filter { counts[.person($0)] != nil }
        roots = [
            Node("Inbox", scope: .inbox, icon: .symbol("tray", color: Theme.inbox)),
            Node("To Read", scope: .reading, icon: .symbol("book", color: Theme.reading)),
            Node("To Share", scope: .sharing, icon: .symbol("paperplane", color: Theme.sharing), children: people.map {
                Node($0, scope: .person($0), icon: .symbol("person.crop.circle", color: Theme.sharing))
            }),
            Node("Projects", children: library.projects.map { Node($0.name, scope: .project($0.id), icon: .dot(Theme.color(of: $0))) }
                + [Node("New Project…", icon: .symbol("plus", color: .secondaryLabelColor))]),
            Node("Library", children: [
                Node("All Bookmarks", scope: .all, icon: .symbol("square.stack", color: .secondaryLabelColor)),
                Node("Done", scope: .finished, icon: .symbol("checkmark.circle", color: Theme.done)),
            ]),
        ]
        isReloading = true
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        isReloading = false
        selectCurrent()
    }

    @objc private func selectCurrent() {
        isReloading = true
        defer { isReloading = false }
        let row = (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Node)?.scope == workspace.scope }
        guard let row else { return outline.deselectAll(nil) }
        if outline.selectedRow != row { outline.selectRowIndexes([row], byExtendingSelection: false) }
    }

    @objc private func updateStatus() {
        let sync = workspace.sync
        syncButton.isHidden = sync.isRunning
        if sync.isRunning { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        status.textColor = sync.problem == nil ? .secondaryLabelColor : .systemRed
        if sync.isRunning {
            status.stringValue = sync.imported > 0 ? "Imported \(sync.imported.formatted())…" : "Checking X…"
        } else if let problem = sync.problem {
            status.stringValue = problem
        } else if let date = workspace.library.lastSync {
            status.stringValue = "Synced \(date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened))"
        } else {
            status.stringValue = "Not synced yet"
        }
        status.toolTip = sync.problem
    }

    // MARK: Outline

    private func children(_ item: Any?) -> [Node] { (item as? Node)?.children ?? roots }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { item == nil ? roots.count : children(item).count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { children(item)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { !(item as! Node).children.isEmpty }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { isHeader(item) }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { !isHeader(item) }
    private func isHeader(_ item: Any) -> Bool { (item as! Node).scope == nil && (item as! Node).icon == nil }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! Node
        let cell = NSTableCellView()
        let title = NSTextField.label(node.title)
        cell.textField = title
        guard let icon = node.icon else {
            title.font = .systemFont(ofSize: 11, weight: .semibold)
            title.textColor = .secondaryLabelColor
            cell.pin(title, insets: NSEdgeInsets(top: 4, left: 2, bottom: 2, right: 0))
            return cell
        }
        if node.scope == nil { title.textColor = .secondaryLabelColor }
        let image = NSImageView(image: icon)
        image.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let count = NSTextField.label(node.scope.flatMap { counts[$0] }?.formatted() ?? "", size: 11, color: .secondaryLabelColor)
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        title.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [image, title, count])
        stack.spacing = 6
        cell.imageView = image
        cell.pin(stack, insets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6))
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let node = outline.item(atRow: outline.selectedRow) as? Node else { return }
        if let scope = node.scope {
            workspace.scope = scope
        } else {
            selectCurrent()
            actions.createProject()
        }
    }

    // MARK: Dropping cards

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let node = item as? Node, let scope = node.scope, scope != .inbox, scope != .all else { return [] }
        outlineView.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let scope = (item as? Node)?.scope else { return false }
        let ids = info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: .bookmarkID) } ?? []
        workspace.drop(ids, on: scope)
        return !ids.isEmpty
    }

    // MARK: Project menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let node = outline.item(atRow: outline.clickedRow) as? Node, case .project(let id)? = node.scope,
              let project = workspace.library.project(id) else { return }
        actions.fillProjectMenu(menu, project)
    }
}
