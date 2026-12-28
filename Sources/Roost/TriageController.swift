import AppKit
import RoostCore

/// Goes through the inbox one bookmark at a time. Each decision sends the card off in its own direction.
final class TriageController: NSViewController {
    var actions: BookmarkActions!
    var onClose: () -> Void = {}
    var onOpenImage: (URL) -> Void = { _ in }

    private let workspace: Workspace
    private let stage = NSView()
    private let progress = NSTextField.label("", size: 13, weight: .medium, color: .secondaryLabelColor)
    private let bar = NSProgressIndicator()
    private var card: NSView?
    private var tweet: TweetView?
    private var current: String?
    private var skipped = Set<String>()
    private var startCount = 0
    private var exit = CGVector.zero

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = PanelView(fill: Theme.canvas, radius: 0)
        startCount = workspace.library.count(in: .inbox)
        bar.isIndeterminate = false
        bar.controlSize = .small
        bar.maxValue = Double(max(startCount, 1))
        bar.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let close = CallbackButton(symbol: "xmark", title: "Close", help: "Close (Esc)") { [weak self] _ in self?.onClose() }
        let header = NSStackView(views: [progress, bar])
        header.spacing = 12

        let hints: [(String, String, String, NSColor, () -> Void)] = [
            ("←", "Done", "checkmark", Theme.done, { [weak self] in self?.decide(.finish) }),
            ("↓", "Project", "folder.badge.plus", .systemOrange, { [weak self] in self?.decide(.project) }),
            ("↑", "Share", "paperplane", Theme.sharing, { [weak self] in self?.decide(.share) }),
            ("→", "Read", "book", Theme.reading, { [weak self] in self?.decide(.read) }),
            ("space", "Skip", "arrow.turn.up.right", .secondaryLabelColor, { [weak self] in self?.skip() }),
        ]
        let legend = NSStackView(views: hints.map { key, title, symbol, color, action in
            let button = CallbackButton(symbol: symbol, title: " \(title)  \(key)") { _ in action() }
            button.image = .symbol(symbol, size: 14, weight: .semibold, color: color)
            button.controlSize = .large
            return button
        })
        legend.spacing = 10

        for child in [stage, header, close, legend] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 14),
            header.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            close.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stage.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stage.bottomAnchor.constraint(equalTo: legend.topAnchor, constant: -20),
            legend.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            legend.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -24),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(advance), name: Library.didChange, object: workspace.library)
        advance()
    }

    // MARK: Decisions

    /// Returns whether the key meant something here.
    func handle(_ key: String) -> Bool {
        switch key {
        case "left", "e": decide(.finish)
        case "right", "r": decide(.read)
        case "up", "s": decide(.share)
        case "down", "p": decide(.project)
        case " ", "j": skip()
        case "k": unskip()
        case "o": current.map { workspace.open([$0]) }
        case "l": current.map { workspace.openLink([$0]) }
        case "v": tweet?.mediaViews.first?.activate()
        case "escape", "t": onClose()
        default: return false
        }
        return true
    }

    private var skipOrder: [String] = []

    private func skip() {
        guard let current else { return }
        skipped.insert(current)
        skipOrder.append(current)
        exit = CGVector(dx: 0, dy: 0)
        advance()
    }

    private func unskip() {
        guard let last = skipOrder.popLast() else { return }
        skipped.remove(last)
        exit = .zero
        advance()
    }

    private func decide(_ action: CardAction) {
        guard let current else { return }
        exit = switch action {
        case .finish: CGVector(dx: -1, dy: 0)
        case .read: CGVector(dx: 1, dy: 0)
        case .share: CGVector(dx: 0, dy: 1)
        case .project: CGVector(dx: 0, dy: -1)
        }
        actions.perform(action, on: [current], in: .inbox)
    }

    // MARK: Cards

    @objc private func advance() {
        let queue = workspace.library.results(in: .inbox)
        let next = queue.first { !skipped.contains($0.id) }
        progress.stringValue = "\(queue.count.formatted()) left in Inbox"
        bar.maxValue = max(bar.maxValue, Double(queue.count))
        bar.doubleValue = bar.maxValue - Double(queue.count)
        guard next?.id != current || card == nil else { return }
        current = next?.id
        dismissCard()
        show(next, remaining: queue.count)
    }

    private func dismissCard() {
        guard let card else { return }
        self.card = nil
        let direction = exit
        exit = .zero
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            card.animator().alphaValue = 0
            card.animator().setFrameOrigin(NSPoint(x: card.frame.minX + direction.dx * 460, y: card.frame.minY + direction.dy * 380))
        } completionHandler: { card.removeFromSuperview() }
    }

    private func show(_ bookmark: Bookmark?, remaining: Int) {
        let holder = PanelView(fill: Theme.card, stroke: Theme.cardBorder, radius: 20)
        if let bookmark {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.scrollerStyle = .overlay
            scroll.automaticallyAdjustsContentInsets = false
            let document = FlippedView()
            document.translatesAutoresizingMaskIntoConstraints = false
            scroll.documentView = document
            let tweet = TweetView(bookmark, textSize: 17) { [weak self] in self?.onOpenImage($0) }
            document.pin(tweet, insets: NSEdgeInsets(top: 26, left: 28, bottom: 28, right: 28))
            holder.pin(scroll)
            let fitting = document.heightAnchor.constraint(equalTo: scroll.heightAnchor)
            fitting.priority = .defaultLow
            NSLayoutConstraint.activate([
                document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
                fitting,
            ])
            self.tweet = tweet
        } else {
            tweet = nil
            let title = NSTextField.label(remaining == 0 ? "Inbox zero" : "That’s all for now", size: 26, weight: .bold)
            let detail = NSTextField.label(remaining == 0 ? "Every bookmark has a place." : "You skipped \(remaining). Press K to go back through them.", size: 14, color: .secondaryLabelColor)
            let stack = NSStackView(views: [NSImageView(image: .symbol("bird", size: 46, weight: .light, color: Theme.done)), title, detail])
            stack.orientation = .vertical
            stack.spacing = 12
            holder.pin(stack, insets: NSEdgeInsets(top: 50, left: 40, bottom: 50, right: 40))
        }
        holder.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(holder, positioned: .below, relativeTo: stage.subviews.first)
        let width = holder.widthAnchor.constraint(equalToConstant: 620)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width,
            holder.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -48),
            holder.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            holder.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            holder.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
        ])
        holder.alphaValue = 0
        card = holder
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            holder.animator().alphaValue = 1
        }
    }
}
