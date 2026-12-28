import AppKit
import RoostCore

enum CardAction: CaseIterable {
    case read, share, project, finish

    var symbol: String {
        switch self {
        case .read: "book"
        case .share: "paperplane"
        case .project: "folder.badge.plus"
        case .finish: "checkmark"
        }
    }

    var help: String {
        switch self {
        case .read: "Read later (R)"
        case .share: "Save to share (S)"
        case .project: "Add to project (P)"
        case .finish: "Done (E)"
        }
    }
}

final class CardView: FlippedView {
    var onAction: ((CardAction, NSView) -> Void)?
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    private var layoutInfo: CardLayout?
    private var style = CardStyle.cards
    private let avatarLayer = ImageLayer()
    private let linkLayer = ImageLayer()
    private var mediaLayers: [ImageLayer] = []
    private let overlay = CardOverlay()
    private lazy var actionBar = makeActionBar()
    private var isHovering = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        avatarLayer.cornerRadius = 17
        layer?.addSublayer(avatarLayer)
        layer?.addSublayer(linkLayer)
        pin(overlay)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ bookmark: Bookmark, layout: CardLayout, style: CardStyle) {
        layoutInfo = layout
        self.style = style
        setAccessibilityLabel("\(bookmark.author.name): \(bookmark.text)")

        avatarLayer.frame = layout.avatar
        avatarLayer.cornerRadius = layout.avatar.height / 2
        avatarLayer.show(bookmark.author.avatarURL?.largeAvatar, maxPixels: 96)

        while mediaLayers.count < layout.media.count {
            let mediaLayer = ImageLayer()
            mediaLayer.cornerRadius = 9
            layer?.insertSublayer(mediaLayer, below: overlay.layer)
            mediaLayers.append(mediaLayer)
        }
        for (index, mediaLayer) in mediaLayers.enumerated() {
            let entry = layout.media.indices.contains(index) ? layout.media[index] : nil
            mediaLayer.isHidden = entry == nil
            mediaLayer.frame = entry?.frame ?? .zero
            mediaLayer.show(entry?.item.url.twimg("small"), maxPixels: 680)
        }
        linkLayer.isHidden = layout.linkImage == nil
        linkLayer.frame = layout.linkImage?.frame ?? .zero
        linkLayer.cornerRadius = 9
        linkLayer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        linkLayer.show(layout.linkImage?.url, maxPixels: 160)

        overlay.videos = layout.media.filter { $0.item.kind != .photo }.map { ($0.frame, $0.item.durationMs) }
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard let info = layoutInfo else { return }
        let radius: CGFloat = style == .cards ? 14 : 10
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: radius, yRadius: radius)
        Theme.card.setFill()
        outline.fill()
        if isSelected {
            NSColor.controlAccentColor.withAlphaComponent(0.1).setFill()
            outline.fill()
        }
        (isSelected ? NSColor.controlAccentColor : isHovering ? .tertiaryLabelColor : Theme.cardBorder).setStroke()
        outline.lineWidth = isSelected ? 2 : 1
        outline.stroke()

        Theme.well.setFill()
        (info.wells + info.media.map(\.frame)).forEach { NSBezierPath(roundedRect: $0, xRadius: 9, yRadius: 9).fill() }
        NSBezierPath(ovalIn: info.avatar).fill()
        for placed in info.texts {
            placed.text.draw(with: placed.frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        drawBadges(info)
    }

    private func drawBadges(_ info: CardLayout) {
        var x = info.badgeOrigin.x
        let limit = bounds.width - CardLayout.padding
        for badge in info.badges {
            let text = NSAttributedString(string: badge.text, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor])
            let width = min(ceil(text.size().width) + 28, 190)
            guard x + width <= limit || x == info.badgeOrigin.x else { break }
            let pill = CGRect(x: x, y: info.badgeOrigin.y, width: min(width, limit - x), height: 22)
            badge.color.withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 11, yRadius: 11).fill()
            let icon = badge.symbol.map { NSImage.symbol($0, size: 9.5, weight: .bold, color: badge.color) } ?? .dot(badge.color, diameter: 8)
            let iconFrame = CGRect(x: pill.minX + 13 - icon.size.width / 2, y: pill.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height)
            icon.draw(in: iconFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            text.draw(with: CGRect(x: pill.minX + 21, y: pill.minY + 4, width: pill.width - 27, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            x += width + 6
        }
    }

    // MARK: Hover actions

    override func mouseEntered(with event: NSEvent) { setHovering(true) }
    override func mouseExited(with event: NSEvent) { setHovering(false) }

    func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        needsDisplay = true
        if hovering || actionBar.superview != nil { actionBar.isHidden = !hovering }
    }

    private func makeActionBar() -> NSView {
        let buttons = CardAction.allCases.map { action in
            let button = CallbackButton(symbol: action.symbol, help: action.help) { [weak self] sender in self?.onAction?(action, sender) }
            button.widthAnchor.constraint(equalToConstant: 28).isActive = true
            button.heightAnchor.constraint(equalToConstant: 26).isActive = true
            return button
        }
        let stack = NSStackView(views: buttons)
        stack.spacing = 0
        let bar = NSVisualEffectView()
        bar.material = .popover
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 9
        bar.layer?.borderWidth = 1
        bar.layer?.borderColor = NSColor.gray.withAlphaComponent(0.25).cgColor
        bar.pin(stack, insets: NSEdgeInsets(top: 1, left: 3, bottom: 1, right: 3))
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        bar.topAnchor.constraint(equalTo: topAnchor, constant: 8).isActive = true
        bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8).isActive = true
        return bar
    }
}

/// Play badges, drawn above the pictures. Never intercepts clicks.
private final class CardOverlay: FlippedView {
    var videos: [(frame: CGRect, durationMs: Double?)] = [] { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for (frame, durationMs) in videos {
            let label = durationMs.map { Duration.milliseconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "GIF"
            let text = NSAttributedString(string: label, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white])
            let width = text.size().width + 26
            let pill = CGRect(x: frame.minX + 7, y: frame.maxY - 28, width: width, height: 21)
            NSColor.black.withAlphaComponent(0.65).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()
            let icon = NSImage.symbol("play.fill", size: 9, weight: .bold, color: .white)
            icon.draw(in: CGRect(x: pill.minX + 7, y: pill.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height))
            text.draw(at: CGPoint(x: pill.minX + 20, y: pill.minY + 3.5))
        }
    }
}

final class CallbackButton: NSButton {
    private var callback: (NSButton) -> Void = { _ in }

    convenience init(symbol: String, title: String = "", help: String? = nil, callback: @escaping (NSButton) -> Void) {
        self.init(frame: .zero)
        self.callback = callback
        self.title = title
        image = .symbol(symbol)
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        isBordered = !title.isEmpty
        bezelStyle = .push
        toolTip = help
        setAccessibilityLabel(help ?? title)
        target = self
        action = #selector(fire)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func fire() { callback(self) }
}

final class CardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("Card")
    var card: CardView { view as! CardView }

    override func loadView() { view = CardView() }
    override var isSelected: Bool { didSet { card.isSelected = isSelected } }

    override func prepareForReuse() {
        super.prepareForReuse()
        card.setHovering(false)
    }
}
