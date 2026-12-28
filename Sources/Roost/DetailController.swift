import AppKit
import RoostCore

/// The selected bookmark in full, with a note and its filing controls pinned below.
final class DetailController: NSViewController, NSTextViewDelegate {
    var actions: BookmarkActions!
    var onOpenImage: (URL) -> Void = { _ in }

    private let workspace: Workspace
    private let scroll = NSScrollView()
    private let content = FlippedView()
    private let footer = NSStackView()
    private let divider = NSBox()
    private let chips = NSStackView()
    private let note = NoteView()
    private let noteBox = PanelView(radius: 10)
    private let placeholder = NSStackView()
    private let placeholderTitle = NSTextField.label("", size: 17, weight: .semibold, color: .secondaryLabelColor)
    private let placeholderHint = NSTextField.label("", size: 12, color: .tertiaryLabelColor, lines: 3)
    private var buttons: [CardAction: NSButton] = [:]
    private var tweet: TweetView?
    private var shownID: String?
    private let noteUndo = UndoManager()

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = NSView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = content
        content.translatesAutoresizingMaskIntoConstraints = false

        for (action, title) in [(CardAction.read, "Read"), (.share, "Share"), (.project, "Project"), (.finish, "Done")] {
            let button = CallbackButton(symbol: action.symbol, title: title, help: action.help) { [weak self] _ in
                guard let self else { return }
                actions.perform(action, on: workspace.selection)
            }
            button.controlSize = .large
            button.font = .systemFont(ofSize: 12, weight: .medium)
            buttons[action] = button
        }
        let row = NSStackView(views: CardAction.allCases.compactMap { buttons[$0] })
        row.distribution = .fillEqually
        row.spacing = 6
        note.delegate = self
        noteBox.pin(note, insets: NSEdgeInsets(top: 8, left: 9, bottom: 8, right: 9))
        chips.spacing = 6
        chips.setClippingResistancePriority(.defaultLow, for: .horizontal)
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 9
        footer.edgeInsets = NSEdgeInsets(top: 11, left: 16, bottom: 16, right: 16)
        for child in [chips, noteBox, row] as [NSView] {
            footer.addArrangedSubview(child)
            child.widthAnchor.constraint(equalTo: footer.widthAnchor, constant: -32).isActive = true
        }

        placeholder.orientation = .vertical
        placeholder.addArrangedSubview(placeholderTitle)
        placeholder.addArrangedSubview(placeholderHint)
        placeholderHint.alignment = .center

        divider.boxType = .separator
        for child in [scroll, divider, footer, placeholder] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        for child in [scroll, divider, footer] as [NSView] {
            child.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            child.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: divider.topAnchor),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            placeholder.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            placeholder.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
        ])
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: Workspace.selectionChanged, object: workspace)
        center.addObserver(self, selector: #selector(refresh), name: Library.didChange, object: workspace.library)
        refresh()
    }

    @objc private func refresh() {
        let selection = workspace.selection
        let bookmark = selection.count == 1 ? workspace.library.bookmark(selection[0]) : nil
        if bookmark?.id != shownID { show(bookmark) }
        placeholder.isHidden = bookmark != nil
        placeholderTitle.stringValue = selection.isEmpty ? "No bookmark selected" : "\(selection.count) bookmarks selected"
        placeholderHint.stringValue = selection.isEmpty ? "Use the arrow keys or J and K to move.\nPress ? for all shortcuts." : "The buttons and shortcuts below apply to all of them."
        footer.isHidden = selection.isEmpty
        divider.isHidden = selection.isEmpty
        noteBox.isHidden = bookmark == nil
        updateChips(selection)
    }

    private func show(_ bookmark: Bookmark?) {
        shownID = bookmark?.id
        tweet?.removeFromSuperview()
        tweet = nil
        noteUndo.removeAllActions()
        note.string = bookmark.map { workspace.library.curation($0.id).note } ?? ""
        note.invalidateIntrinsicContentSize()
        guard let bookmark else { return }
        let tweet = TweetView(bookmark) { [weak self] in self?.onOpenImage($0) }
        content.pin(tweet, insets: NSEdgeInsets(top: 16, left: 18, bottom: 24, right: 18))
        self.tweet = tweet
        scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
    }

    private func updateChips(_ ids: [String]) {
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let states = ids.map(workspace.library.curation)
        guard let first = states.first else { return }
        buttons[.read]?.contentTintColor = states.allSatisfy { $0.reading == .queued } ? Theme.reading : nil
        buttons[.share]?.contentTintColor = states.allSatisfy { $0.sharing == .queued } ? Theme.sharing : nil
        buttons[.finish]?.title = workspace.scope == .finished ? "Undo" : "Done"
        let people = states.dropFirst().reduce(first.people) { $0.intersection($1.people) }
        let shared = states.dropFirst().reduce(first.projects) { $0.intersection($1.projects) }
        if states.allSatisfy({ $0.sharing == .queued }) {
            chips.addArrangedSubview(CallbackButton(symbol: "square.and.arrow.up", title: "Send…", help: "Send now, then mark as shared (⇧S)") { [weak self] in
                self?.actions.send(ids, from: $0)
            })
            for person in people.sorted() {
                chips.addArrangedSubview(Chip(person, icon: .symbol("person.fill", size: 10, color: Theme.sharing), color: Theme.sharing) { [weak self] in
                    self?.workspace.removePerson(person, from: ids)
                })
            }
        }
        for project in workspace.library.projects where shared.contains(project.id) {
            chips.addArrangedSubview(Chip(project.name, icon: .dot(Theme.color(of: project), diameter: 8), color: Theme.color(of: project)) { [weak self] in
                self?.workspace.toggle(project, for: ids)
            })
        }
        chips.isHidden = chips.arrangedSubviews.isEmpty
    }

    // MARK: Note

    func focusNote() {
        guard shownID != nil else { return }
        view.window?.makeFirstResponder(note)
    }

    func textDidChange(_ notification: Notification) {
        note.invalidateIntrinsicContentSize()
        if let shownID { workspace.setNote(note.string, for: shownID) }
    }

    func undoManager(for view: NSTextView) -> UndoManager? { noteUndo }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation) else { return false }
        (view.window?.windowController as? MainWindowController)?.focusGrid()
        return true
    }

    func playMedia() { tweet?.mediaViews.first?.activate() }
}

final class NoteView: NSTextView {
    convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 200, height: 18), textContainer: nil)
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        let container = textContainer ?? NSTextContainer(size: NSSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
        if textContainer == nil {
            let manager = NSLayoutManager()
            manager.addTextContainer(container)
            Self.storage.addLayoutManager(manager)
        }
        super.init(frame: frame, textContainer: container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        font = .systemFont(ofSize: 13)
        textColor = .labelColor
        isRichText = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        setAccessibilityLabel("Note")
    }

    private static let storage = NSTextStorage()
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: min(max(17, ceil(layoutManager.usedRect(for: textContainer).height)), 120))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        ("Add a note: why did you save this?" as NSString).draw(at: .zero, withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.placeholderTextColor])
    }
}

final class Chip: PanelView {
    init(_ title: String, icon: NSImage, color: NSColor, onRemove: @escaping () -> Void) {
        super.init(fill: color.withAlphaComponent(0.16), radius: 12)
        let label = NSTextField.label(title, size: 12, weight: .medium)
        let remove = CallbackButton(symbol: "xmark", help: "Remove \(title)") { _ in onRemove() }
        remove.image = .symbol("xmark", size: 8, weight: .bold)
        remove.contentTintColor = .secondaryLabelColor
        let stack = NSStackView(views: [NSImageView(image: icon), label, remove])
        stack.spacing = 4
        pin(stack, insets: NSEdgeInsets(top: 0, left: 7, bottom: 0, right: 7))
        heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }
}
