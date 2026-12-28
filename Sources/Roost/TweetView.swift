import AppKit
import AVKit
import RoostCore

/// Selectable text that grows to fit its content.
final class ProseView: NSTextView {
    convenience init(_ text: NSAttributedString) {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        self.init(frame: .zero, textContainer: container)
        ownedStorage = storage
        isEditable = false
        drawsBackground = false
        textContainerInset = .zero
        linkTextAttributes = [.foregroundColor: NSColor.linkColor, .cursor: NSCursor.pointingHand]
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    private var ownedStorage: NSTextStorage?

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else { return .zero }
        layoutManager.ensureLayout(for: textContainer)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(layoutManager.usedRect(for: textContainer).height))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    static func styled(_ text: String, links: [Link], size: CGFloat, color: NSColor = .labelColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * 0.24
        let shortened = links.reduce(text) { $0.replacingOccurrences(of: $1.url.absoluteString, with: $1.display) }
        let result = NSMutableAttributedString(string: shortened, attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: paragraph,
        ])
        let whole = NSRange(location: 0, length: result.length)
        for match in mention.matches(in: shortened, range: whole) {
            let name = (shortened as NSString).substring(with: match.range(at: 1))
            result.addAttribute(.link, value: URL(string: "https://x.com/\(name)")!, range: match.range)
        }
        for link in links {
            let range = (shortened as NSString).range(of: link.display)
            if range.location != NSNotFound { result.addAttribute(.link, value: link.url, range: range) }
        }
        return result
    }

    private static let mention = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_@])@([A-Za-z0-9_]{1,15})")
}

final class MediaView: NSView {
    private let item: Media
    private let imageLayer = ImageLayer()
    private let onOpenImage: (URL) -> Void
    private var player: AVPlayerView?
    private let playBadge = NSImageView(image: NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 52, weight: .regular).applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.6)])))!)

    init(_ item: Media, onOpenImage: @escaping (URL) -> Void) {
        self.item = item
        self.onOpenImage = onOpenImage
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.gray.withAlphaComponent(0.15).cgColor
        layer?.addSublayer(imageLayer)
        imageLayer.show(item.url.twimg("medium"), maxPixels: 1400)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.alt ?? (item.kind == .photo ? "Picture" : "Play video"))
        guard item.kind != .photo else { return }
        playBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(playBadge)
        playBadge.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
        playBadge.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds
    }

    override func resetCursorRects() { if player == nil { addCursorRect(bounds, cursor: .pointingHand) } }
    override func mouseUp(with event: NSEvent) { activate() }
    override func accessibilityPerformPress() -> Bool {
        activate()
        return true
    }

    func activate() {
        guard item.kind != .photo, let url = item.videoURL else { return onOpenImage(item.url.twimg("large")) }
        if let player = player?.player { return player.rate == 0 ? player.play() : player.pause() }
        let view = AVPlayerView()
        view.player = AVPlayer(url: url)
        view.controlsStyle = .inline
        pin(view)
        playBadge.isHidden = true
        player = view
        view.player?.play()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { player?.player?.pause() }
    }
}

final class LinkRow: PanelView {
    private let url: URL
    private let imageLayer = ImageLayer()
    private let hasImage: Bool

    init(_ link: Link) {
        url = link.url
        hasImage = link.imageURL != nil
        super.init()
        layer?.masksToBounds = true
        let title = NSTextField.label(link.title ?? link.display, weight: .semibold, lines: 2)
        let host = NSTextField.label(link.host, size: 11.5, color: .secondaryLabelColor)
        let stack = NSStackView(views: [title] + (link.summary.map { [NSTextField.label($0, size: 12, color: .secondaryLabelColor, lines: 2)] } ?? []) + [host])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        pin(stack, insets: NSEdgeInsets(top: 11, left: hasImage ? 92 : 13, bottom: 11, right: 13))
        if hasImage {
            layer?.addSublayer(imageLayer)
            imageLayer.show(link.imageURL, maxPixels: 240)
            heightAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true
        }
        toolTip = url.absoluteString
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
        setAccessibilityLabel(link.title ?? link.display)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        imageLayer.frame = CGRect(x: 0, y: 0, width: 80, height: bounds.height)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseUp(with event: NSEvent) { NSWorkspace.shared.open(url) }
    override func accessibilityPerformPress() -> Bool { NSWorkspace.shared.open(url) }
}

/// One post in full: author, text, media, links and the quoted post.
final class TweetView: NSStackView {
    private(set) var mediaViews: [MediaView] = []

    init(_ bookmark: Bookmark, textSize: CGFloat = 15.5, isQuote: Bool = false, onOpenImage: @escaping (URL) -> Void) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 14
        add(AuthorRow(bookmark, avatarSize: isQuote ? 26 : 42))
        if !bookmark.text.isEmpty {
            add(ProseView(ProseView.styled(bookmark.text, links: bookmark.links, size: textSize)))
        }
        addMedia(bookmark.media, onOpenImage)
        bookmark.links.forEach { add(LinkRow($0)) }
        if let quoted = bookmark.quoted {
            let well = PanelView(radius: 14)
            let quote = TweetView(quoted, textSize: textSize - 1.5, isQuote: true, onOpenImage: onOpenImage)
            well.pin(quote, insets: NSEdgeInsets(top: 13, left: 13, bottom: 13, right: 13))
            mediaViews += quote.mediaViews
            add(well)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func add(_ view: NSView) {
        addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    private func addMedia(_ media: [Media], _ onOpenImage: @escaping (URL) -> Void) {
        for start in stride(from: 0, to: media.count, by: 2) {
            let pair = media[start..<min(start + 2, media.count)].map { MediaView($0, onOpenImage: onOpenImage) }
            mediaViews += pair
            let row = NSStackView(views: pair)
            row.spacing = 6
            row.distribution = .fillEqually
            add(row)
            let ratio = pair.count == 1 ? min(max(media[start].aspectRatio, 0.7), 3) : 2
            row.heightAnchor.constraint(equalTo: row.widthAnchor, multiplier: 1 / ratio).isActive = true
            pair.forEach { $0.heightAnchor.constraint(equalTo: row.heightAnchor).isActive = true }
        }
    }
}

private final class AuthorRow: NSView {
    private let avatar = ImageLayer()
    private let size: CGFloat

    init(_ bookmark: Bookmark, avatarSize: CGFloat) {
        size = avatarSize
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(avatar)
        avatar.cornerRadius = size / 2
        avatar.backgroundColor = NSColor.gray.withAlphaComponent(0.2).cgColor
        avatar.show(bookmark.author.avatarURL?.largeAvatar, maxPixels: 96)
        let isSmall = size < 30
        let name = NSTextField.label(bookmark.author.name, size: isSmall ? 13 : 15, weight: .semibold)
        let meta = NSTextField.label("@\(bookmark.author.username) · \(bookmark.date.formatted(date: .abbreviated, time: .omitted))", size: isSmall ? 11.5 : 12.5, color: .secondaryLabelColor)
        let stack = NSStackView(views: [name, meta])
        stack.orientation = isSmall ? .horizontal : .vertical
        stack.alignment = isSmall ? .firstBaseline : .leading
        stack.spacing = isSmall ? 6 : 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: size),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: size + 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        avatar.frame = CGRect(x: 0, y: 0, width: size, height: size)
    }
}

/// A picture on its own, over a dimmed window. Any click or key closes it.
final class Lightbox: NSView {
    private let imageLayer = ImageLayer()

    init(_ url: URL) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.88).cgColor
        imageLayer.contentsGravity = .resizeAspect
        layer?.addSublayer(imageLayer)
        imageLayer.show(url, maxPixels: 3000)
    }

    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        imageLayer.frame = bounds.insetBy(dx: 40, dy: 40)
    }

    override func mouseDown(with event: NSEvent) { removeFromSuperview() }
}
