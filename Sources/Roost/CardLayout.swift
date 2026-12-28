import AppKit
import RoostCore

/// Where everything goes on a card of a given width. Pure geometry, so the grid can size cards before creating them.
struct CardLayout {
    struct Badge {
        var symbol: String?
        var text: String
        var color: NSColor
    }

    struct Placed {
        var text: NSAttributedString
        var frame: CGRect
    }

    static let padding: CGFloat = 14
    private static let maxBodyCharacters = 700

    var avatar = CGRect.zero
    var texts: [Placed] = []
    var media: [(item: Media, frame: CGRect)] = []
    var wells: [CGRect] = []
    var linkImage: (url: URL, frame: CGRect)?
    var badges: [Badge] = []
    var badgeOrigin = CGPoint.zero
    var height: CGFloat = 0

    init(_ bookmark: Bookmark, _ curation: Curation, projects: [Project], style: CardStyle, width: CGFloat) {
        badges = Self.badges(curation, projects: projects)
        switch style {
        case .cards: layOutCard(bookmark, note: curation.note, width: width)
        case .list: layOutRow(bookmark, note: curation.note, width: width)
        }
    }

    private mutating func layOutCard(_ bookmark: Bookmark, note: String, width: CGFloat) {
        let left = Self.padding, inner = width - Self.padding * 2
        var y = Self.padding
        avatar = CGRect(x: left, y: y, width: 34, height: 34)
        place(bookmark.author.name, .name, at: CGPoint(x: left + 43, y: y), width: inner - 43, lines: 1)
        place("@\(bookmark.author.username) · \(shortDate(bookmark.date))", .meta, at: CGPoint(x: left + 43, y: y + 17), width: inner - 43, lines: 1)
        y += 34 + 10

        let body = Self.excerpt(of: bookmark)
        if !body.isEmpty { y += place(body, .body, at: CGPoint(x: left, y: y), width: inner, lines: bookmark.media.isEmpty ? 12 : 6) + 10 }

        if let first = bookmark.media.first {
            let isSingle = bookmark.media.count == 1
            let height = isSingle ? inner / min(max(first.aspectRatio, 1.15), 2.4) : inner * 0.56
            let tile = isSingle ? inner : (inner - 4) / 2
            for (index, item) in bookmark.media.prefix(2).enumerated() {
                media.append((item, CGRect(x: left + CGFloat(index) * (tile + 4), y: y, width: tile, height: floor(height))))
            }
            y += floor(height) + 10
        } else if let link = bookmark.links.first {
            y += placeLink(link, at: CGPoint(x: left, y: y), width: inner) + 10
        }

        if let quoted = bookmark.quoted {
            let top = y
            y += 9
            y += place("\(quoted.author.name)", .quoteName, at: CGPoint(x: left + 11, y: y), width: inner - 22, lines: 1) + 2
            y += place(Self.excerpt(of: quoted), .quote, at: CGPoint(x: left + 11, y: y), width: inner - 22, lines: 4) + 9
            if bookmark.media.isEmpty, let item = quoted.media.first {
                let imageHeight = floor((inner - 22) / min(max(item.aspectRatio, 1.2), 2.4))
                media.append((item, CGRect(x: left + 11, y: y, width: inner - 22, height: imageHeight)))
                y += imageHeight + 11
            }
            wells.append(CGRect(x: left, y: top, width: inner, height: y - top))
            y += 10
        }
        if !note.isEmpty { y += place(note, .note, at: CGPoint(x: left, y: y), width: inner, lines: 3) + 10 }
        if !badges.isEmpty {
            badgeOrigin = CGPoint(x: left, y: y)
            y += 22 + 10
        }
        height = ceil(y - 10 + Self.padding)
    }

    private mutating func layOutRow(_ bookmark: Bookmark, note: String, width: CGFloat) {
        let item = bookmark.media.first ?? bookmark.quoted?.media.first
        let thumbnail = CGSize(width: 128, height: 80)
        let left = Self.padding + 44
        let inner = width - left - Self.padding - (item == nil ? 0 : thumbnail.width + 14)
        avatar = CGRect(x: Self.padding, y: 13, width: 32, height: 32)
        var y: CGFloat = 12
        let name = Placed.Style.name.string("\(bookmark.author.name)  ")
        let heading = NSMutableAttributedString(attributedString: name)
        heading.append(Placed.Style.meta.string("@\(bookmark.author.username) · \(shortDate(bookmark.date))"))
        texts.append(Placed(text: heading, frame: CGRect(x: left, y: y, width: inner, height: 17)))
        y += 20
        let text = Self.excerpt(of: bookmark).replacingOccurrences(of: "\n\n", with: "\n")
        y += place(text.isEmpty ? (bookmark.quoted.map(Self.excerpt) ?? "") : text, .body, at: CGPoint(x: left, y: y), width: inner, lines: 3) + 6
        if let link = bookmark.links.first {
            y += place("↗ \(link.title ?? link.display)", .meta, at: CGPoint(x: left, y: y), width: inner, lines: 1) + 6
        }
        if !note.isEmpty { y += place(note, .note, at: CGPoint(x: left, y: y), width: inner, lines: 1) + 6 }
        if !badges.isEmpty {
            badgeOrigin = CGPoint(x: left, y: y + 2)
            y += 24 + 6
        }
        if let item {
            media = [(item, CGRect(x: width - Self.padding - thumbnail.width, y: 13, width: thumbnail.width, height: thumbnail.height))]
        }
        height = ceil(max(y + 6, item == nil ? 58 : thumbnail.height + 26))
    }

    private mutating func placeLink(_ link: Link, at origin: CGPoint, width: CGFloat) -> CGFloat {
        let imageSide: CGFloat = link.imageURL == nil ? 0 : 58
        let textX = origin.x + (imageSide > 0 ? imageSide + 11 : 11)
        let textWidth = width - (textX - origin.x) - 11
        var y = origin.y + 9
        y += place(link.title ?? link.display, .quoteName, at: CGPoint(x: textX, y: y), width: textWidth, lines: 2) + 2
        y += place(link.host, .meta, at: CGPoint(x: textX, y: y), width: textWidth, lines: 1) + 9
        let height = max(y - origin.y, imageSide)
        if let url = link.imageURL { linkImage = (url, CGRect(x: origin.x, y: origin.y, width: imageSide, height: height)) }
        wells.append(CGRect(x: origin.x, y: origin.y, width: width, height: height))
        return height
    }

    @discardableResult
    private mutating func place(_ text: String, _ style: Placed.Style, at origin: CGPoint, width: CGFloat, lines: Int) -> CGFloat {
        let string = style.string(text.count > lines * 75 ? String(text.prefix(lines * 75)) + "…" : text)
        let limit = style.cachedLineHeight * CGFloat(lines)
        let measured = lines == 1 ? limit : string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin).height
        let height = ceil(min(measured, limit))
        texts.append(Placed(text: string, frame: CGRect(x: origin.x, y: origin.y, width: width, height: height)))
        return height
    }

    /// Links get their own row on the card, so a trailing URL would only repeat it.
    private static func excerpt(of bookmark: Bookmark) -> String {
        var text = bookmark.text.count > maxBodyCharacters ? String(bookmark.text.prefix(maxBodyCharacters)) : bookmark.text
        for link in bookmark.links {
            let raw = link.url.absoluteString
            text = text.hasSuffix(raw) ? String(text.dropLast(raw.count)) : text.replacingOccurrences(of: raw, with: link.display)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func badges(_ curation: Curation, projects: [Project]) -> [Badge] {
        var badges: [Badge] = []
        if curation.reading != .none {
            badges.append(Badge(symbol: curation.reading == .done ? "checkmark" : "book", text: curation.reading == .done ? "Read" : "To read", color: Theme.reading))
        }
        if curation.sharing != .none {
            let people = curation.people.sorted().joined(separator: ", ")
            let fallback = curation.sharing == .done ? "Shared" : "To share"
            badges.append(Badge(symbol: curation.sharing == .done ? "checkmark" : "paperplane", text: people.isEmpty ? fallback : people, color: Theme.sharing))
        }
        badges += projects.filter { curation.projects.contains($0.id) }.map { Badge(symbol: nil, text: $0.name, color: Theme.color(of: $0)) }
        if curation.archived { badges.append(Badge(symbol: "checkmark", text: "Done", color: Theme.done)) }
        return badges
    }
}

extension CardLayout.Placed {
    enum Style: CaseIterable {
        case name, meta, body, quoteName, quote, note

        var font: NSFont {
            switch self {
            case .name: .systemFont(ofSize: 13, weight: .semibold)
            case .meta: .systemFont(ofSize: 11.5)
            case .body: .systemFont(ofSize: 13)
            case .quoteName: .systemFont(ofSize: 12, weight: .semibold)
            case .quote: .systemFont(ofSize: 12)
            case .note: NSFontManager.shared.convert(.systemFont(ofSize: 12.5), toHaveTrait: .italicFontMask)
            }
        }

        var color: NSColor {
            switch self {
            case .name, .body, .quoteName: .labelColor
            case .meta, .quote: .secondaryLabelColor
            case .note: .systemOrange
            }
        }

        var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + (self == .body ? 2 : 1) }

        func string(_ text: String) -> NSAttributedString { NSAttributedString(string: text, attributes: Self.attributes[self]) }

        private static let lineHeights = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.lineHeight) })
        var cachedLineHeight: CGFloat { Self.lineHeights[self]! }

        private static let attributes = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeAttributes()) })

        private func makeAttributes() -> [NSAttributedString.Key: Any] {
            let lineHeight = lineHeight
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
            return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        }
    }
}
