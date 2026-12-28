import AppKit
import RoostCore

extension NSPasteboard.PasteboardType {
    static let bookmarkID = NSPasteboard.PasteboardType("se.roost.bookmark-id")
}

final class MasonryLayout: NSCollectionViewLayout {
    var heights: (CGFloat) -> [CGFloat] = { _ in [] }
    var style = CardStyle.cards
    private(set) var masonry = Masonry(heights: [], width: 400, columns: 1, spacing: 0, inset: 0)
    private var width: CGFloat = 0
    /// Cards grow in steps, so most of a window resize needs no text measuring.
    private static let widthStep: CGFloat = 16

    override func prepare() {
        width = collectionView?.bounds.width ?? 0
        guard width > 80 else { return }
        let inset: CGFloat = 16
        let spacing: CGFloat = style == .cards ? 14 : 8
        let columns = style == .cards ? Masonry.columns(for: width - inset * 2, minimum: 270, spacing: spacing) : 1
        let gaps = spacing * CGFloat(columns - 1)
        let itemWidth = floor((width - inset * 2 - gaps) / CGFloat(columns) / Self.widthStep) * Self.widthStep
        let sideInset = (width - gaps - itemWidth * CGFloat(columns)) / 2
        masonry = Masonry(heights: heights(itemWidth), width: width, columns: columns, spacing: spacing, inset: sideInset, topInset: inset)
    }

    override var collectionViewContentSize: NSSize { NSSize(width: width, height: masonry.contentHeight) }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        masonry.frames.indices.filter { masonry.frames[$0].intersects(rect) }.map(attributes)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        masonry.frames.indices.contains(indexPath.item) ? attributes(indexPath.item) : nil
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool { newBounds.width != width }

    private func attributes(_ index: Int) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
        attributes.frame = masonry.frames[index]
        return attributes
    }
}

final class GridCollectionView: NSCollectionView {
    var menuForItem: ((IndexPath) -> NSMenu?)?
    var onDoubleClick: (() -> Void)?

    override func menu(for event: NSEvent) -> NSMenu? {
        indexPathForItem(at: convert(event.locationInWindow, from: nil)).flatMap { menuForItem?($0) }
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2, indexPathForItem(at: convert(event.locationInWindow, from: nil)) != nil { onDoubleClick?() }
    }
}

final class GridController: NSViewController, NSCollectionViewDelegate {
    private struct Measured {
        var curation: Curation
        var width: CGFloat
        var layout: CardLayout
    }

    let collectionView = GridCollectionView()
    var actions: BookmarkActions!
    private let workspace: Workspace
    private let layout = MasonryLayout()
    private let scrollView = NSScrollView()
    private let filterBar: FilterBar
    private let emptyView = EmptyView()
    private var measured: [String: Measured] = [:]
    private var dataSource: NSCollectionViewDiffableDataSource<Int, String>!
    private var shownScope: Scope?
    private var shownProjects: [Project] = []
    private var isUpdatingSelection = false

    init(workspace: Workspace) {
        self.workspace = workspace
        filterBar = FilterBar(workspace: workspace)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = PanelView(fill: Theme.canvas, radius: 0)
        layout.style = workspace.style
        layout.heights = { [weak self] width in
            guard let self else { return [] }
            let ids = dataSource.snapshot().itemIdentifiers
            measure(ids, width: width)
            return ids.map { self.measured[$0]?.layout.height ?? 0 }
        }
        collectionView.collectionViewLayout = layout
        collectionView.register(CardItem.self, forItemWithIdentifier: CardItem.identifier)
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = true
        collectionView.backgroundColors = [.clear]
        collectionView.delegate = self
        collectionView.setDraggingSourceOperationMask([.copy, .link], forLocal: false)
        collectionView.setAccessibilityLabel("Bookmarks")
        collectionView.menuForItem = { [weak self] in self?.menu(at: $0) }
        collectionView.onDoubleClick = { [weak self] in self.map { $0.workspace.open($0.workspace.selection) } }
        dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] view, path, id in
            let item = view.makeItem(withIdentifier: CardItem.identifier, for: path)
            self?.configure(item, id)
            return item
        }

        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        for child in [filterBar, scrollView, emptyView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            filterBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filterBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterBar.heightAnchor.constraint(equalToConstant: 42),
            scrollView.topAnchor.constraint(equalTo: filterBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyView.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyView.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(resultsChanged), name: Workspace.resultsChanged, object: workspace)
        center.addObserver(self, selector: #selector(selectionChanged), name: Workspace.selectionChanged, object: workspace)
        center.addObserver(self, selector: #selector(styleChanged), name: Workspace.styleChanged, object: workspace)
        center.addObserver(self, selector: #selector(updateEmptyState), name: Workspace.syncChanged, object: workspace)
        resultsChanged()
    }

    // MARK: Content

    private func measure(_ ids: [String], width: CGFloat) {
        let library = workspace.library
        let stale = ids.compactMap { id -> (Bookmark, Curation)? in
            let curation = library.curation(id)
            if let hit = measured[id], hit.width == width, hit.curation == curation { return nil }
            return library.bookmark(id).map { ($0, curation) }
        }
        guard !stale.isEmpty else { return }
        let (projects, style) = (library.projects, workspace.style)
        let layouts = [CardLayout](unsafeUninitializedCapacity: stale.count) { buffer, count in
            nonisolated(unsafe) let start = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: stale.count) { index in
                let (bookmark, curation) = stale[index]
                (start + index).initialize(to: CardLayout(bookmark, curation, projects: projects, style: style, width: width))
            }
            count = stale.count
        }
        for ((bookmark, curation), layout) in zip(stale, layouts) {
            measured[bookmark.id] = Measured(curation: curation, width: width, layout: layout)
        }
    }

    private func configure(_ item: NSCollectionViewItem, _ id: String) {
        guard let item = item as? CardItem, let bookmark = workspace.library.bookmark(id),
              let width = layout.masonry.frames.first?.width else { return }
        measure([id], width: width)
        guard let info = measured[id]?.layout else { return }
        item.card.show(bookmark, layout: info, style: workspace.style)
        item.card.onAction = { [weak self] action, _ in self?.actions.perform(action, on: [id]) }
    }

    @objc private func resultsChanged() {
        let previous = dataSource.snapshot().itemIdentifiers
        let ids = workspace.results.map(\.id)
        let isNewList = shownScope != workspace.scope
        shownScope = workspace.scope
        if workspace.library.projects != shownProjects {
            shownProjects = workspace.library.projects
            measured = measured.filter { $0.value.curation.projects.isEmpty }
        }

        if ids != previous {
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids)
            let isSmallChange = !isNewList && abs(ids.count - previous.count) <= 30 && !workspace.isFiltering
            dataSource.apply(snapshot, animatingDifferences: isSmallChange && view.window != nil)
        }
        layout.invalidateLayout()
        collectionView.layoutSubtreeIfNeeded()
        reconfigureVisible()
        if isNewList { scrollView.contentView.scroll(to: .zero) }
        keepSelection(previous: previous, current: ids, isNewList: isNewList)
        filterBar.refresh()
        updateEmptyState()
    }

    private func reconfigureVisible() {
        for item in collectionView.visibleItems() {
            guard let path = collectionView.indexPath(for: item), let id = dataSource.itemIdentifier(for: path) else { continue }
            configure(item, id)
        }
    }

    /// When the selected card is filed away, moves on to the one that takes its place.
    private func keepSelection(previous: [String], current: [String], isNewList: Bool) {
        let currentSet = Set(current)
        let surviving = workspace.selection.filter(currentSet.contains)
        if surviving.isEmpty, !isNewList, let anchor = workspace.selection.first.flatMap(previous.firstIndex), !current.isEmpty {
            let next = previous[anchor...].first(where: currentSet.contains) ?? current.last!
            workspace.selection = [next]
            reveal(next)
        } else {
            workspace.selection = surviving
        }
        selectionChanged()
    }

    @objc private func styleChanged() {
        measured = [:]
        layout.style = workspace.style
        layout.invalidateLayout()
        collectionView.reloadData()
        collectionView.layoutSubtreeIfNeeded()
        reconfigureVisible()
        selectionChanged()
        workspace.selection.first.map(reveal)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        reconfigureVisible()
    }

    @objc private func updateEmptyState() {
        emptyView.isHidden = !workspace.results.isEmpty
        guard workspace.results.isEmpty else { return }
        emptyView.show(workspace)
    }

    // MARK: Selection

    @objc private func selectionChanged() {
        let paths = Set(workspace.selection.compactMap { dataSource.indexPath(for: $0) })
        guard paths != collectionView.selectionIndexPaths else { return }
        isUpdatingSelection = true
        collectionView.selectionIndexPaths = paths
        isUpdatingSelection = false
    }

    private func selectionEdited() {
        guard !isUpdatingSelection else { return }
        workspace.selection = collectionView.selectionIndexPaths.sorted().compactMap { dataSource.itemIdentifier(for: $0) }
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { selectionEdited() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { selectionEdited() }

    func step(by offset: Int, extending: Bool = false) {
        move(extending: extending) { min(max($0 + offset, 0), self.workspace.results.count - 1) }
    }

    func move(_ direction: Masonry.Direction, extending: Bool) {
        move(extending: extending) { self.layout.masonry.neighbor(of: $0, direction) }
    }

    private var cursorID: String?

    private func move(extending: Bool, to target: (Int) -> Int?) {
        let ids = workspace.results.map(\.id)
        guard !ids.isEmpty else { return }
        let anchor = (cursorID.flatMap { workspace.selection.contains($0) ? $0 : nil } ?? workspace.selection.last).flatMap(ids.firstIndex)
        guard let index = anchor.map(target) ?? 0 else { return }
        let id = ids[index]
        cursorID = id
        workspace.selection = extending ? workspace.selection.filter { $0 != id } + [id] : [id]
        reveal(id)
    }

    private func reveal(_ id: String) {
        guard let path = dataSource.indexPath(for: id), let frame = layout.layoutAttributesForItem(at: path)?.frame else { return }
        collectionView.scrollToVisible(frame.insetBy(dx: 0, dy: -16))
    }

    // MARK: Menu and dragging

    private func menu(at path: IndexPath) -> NSMenu? {
        guard let id = dataSource.itemIdentifier(for: path) else { return nil }
        if !workspace.selection.contains(id) { workspace.selection = [id] }
        return actions.contextMenu(for: id)
    }

    func collectionView(_ collectionView: NSCollectionView, canDragItemsAt indexPaths: Set<IndexPath>, with event: NSEvent) -> Bool { true }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard let id = dataSource.itemIdentifier(for: indexPath), let bookmark = workspace.library.bookmark(id) else { return nil }
        let item = NSPasteboardItem()
        item.setString(id, forType: .bookmarkID)
        item.setString(bookmark.webURL.absoluteString, forType: .URL)
        item.setString(bookmark.webURL.absoluteString, forType: .string)
        return item
    }
}

/// Kind filters and sort order, above the cards.
final class FilterBar: NSView {
    private let workspace: Workspace
    private var chips: [(Kind, NSButton)] = []
    private let sort = NSPopUpButton(frame: .zero, pullsDown: false)
    private static let orders: [(Order, String)] = [
        (.newest, "Newest First"), (.oldest, "Oldest First"), (.mostLiked, "Most Liked"), (.author, "By Author"), (.shuffled, "Shuffle"),
    ]

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(frame: .zero)
        let names: [(Kind, String, String)] = [
            (.video, "Video", "play.rectangle"), (.image, "Images", "photo"), (.link, "Links", "link"), (.long, "Long Reads", "text.alignleft"),
        ]
        for (index, (kind, title, symbol)) in names.enumerated() {
            let chip = NSButton(title: title, image: .symbol(symbol, size: 11), target: self, action: #selector(toggleKind))
            chip.setButtonType(.pushOnPushOff)
            chip.bezelStyle = .accessoryBar
            chip.imagePosition = .imageLeading
            chip.tag = index
            chips.append((kind, chip))
        }
        for (_, title) in Self.orders { sort.addItem(withTitle: title) }
        sort.isBordered = false
        sort.controlSize = .small
        sort.font = .systemFont(ofSize: 12)
        sort.target = self
        sort.action = #selector(changeOrder)
        sort.setAccessibilityLabel("Sort order")

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: chips.map(\.1) + [spacer, sort])
        stack.spacing = 6
        stack.setClippingResistancePriority(.defaultLow, for: .horizontal)
        stack.setVisibilityPriority(.mustHold, for: sort)
        pin(stack, insets: NSEdgeInsets(top: 6, left: 14, bottom: 4, right: 14))
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        for (kind, chip) in chips { chip.state = workspace.kinds.contains(kind) ? .on : .off }
        sort.selectItem(at: Self.orders.firstIndex { $0.0 == workspace.order } ?? 0)
    }

    @objc private func toggleKind(_ sender: NSButton) { workspace.kinds.formSymmetricDifference([chips[sender.tag].0]) }
    @objc private func changeOrder() { workspace.order = Self.orders[sort.indexOfSelectedItem].0 }
}

final class EmptyView: NSStackView {
    private let icon = NSImageView()
    private let title = NSTextField.label("", size: 19, weight: .semibold)
    private let message = NSTextField.label("", color: .secondaryLabelColor, lines: 5)
    private var button = NSButton()

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 8
        message.alignment = .center
        [icon, title, message].forEach(addArrangedSubview)
        setCustomSpacing(14, after: icon)
        setCustomSpacing(16, after: message)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ workspace: Workspace) {
        let content = Self.content(workspace)
        icon.image = .symbol(content.symbol, size: 40, weight: .light, color: .tertiaryLabelColor)
        title.stringValue = content.title
        message.stringValue = content.message
        button.removeFromSuperview()
        guard let (label, action) = content.button else { return }
        button = CallbackButton(symbol: "arrow.down.circle", title: label) { _ in action() }
        button.controlSize = .large
        button.keyEquivalent = "\r"
        addArrangedSubview(button)
    }

    private static func content(_ workspace: Workspace) -> (symbol: String, title: String, message: String, button: (String, () -> Void)?) {
        if workspace.library.bookmarks.isEmpty {
            if workspace.sync.isRunning { return ("bird", "Fetching your bookmarks…", "The newest ones appear first.", nil) }
            let message = workspace.sync.problem ?? "Roost uses bird and the X login in your browser. Everything you organize stays on this Mac."
            return ("bird", "Bring in your bookmarks", message, ("Import from X", workspace.startSync))
        }
        if workspace.isFiltering {
            return ("magnifyingglass", "No matches", "Nothing in \(workspace.title(of: workspace.scope)) fits this search and filter.", ("Clear Filters", {
                workspace.kinds = []
                workspace.search = ""
            }))
        }
        switch workspace.scope {
        case .inbox: return ("tray", "Inbox zero", "Every bookmark has a place.", nil)
        case .reading: return ("book", "Nothing to read", "Press R on a bookmark to save it for later.", nil)
        case .sharing, .person: return ("paperplane", "Nothing to share", "Press S on a bookmark and say who it’s for.", nil)
        case .project: return ("folder", "Empty project", "Press P on a bookmark, or drag it here from another list.", nil)
        case .all, .finished: return ("checkmark.circle", "Nothing here yet", "Finished bookmarks end up here.", nil)
        }
    }
}
