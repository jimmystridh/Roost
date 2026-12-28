import Foundation

public struct Author: Codable, Hashable, Sendable {
    public var username: String
    public var name: String
    public var avatarURL: URL?

    public init(username: String, name: String, avatarURL: URL? = nil) {
        self.username = username
        self.name = name
        self.avatarURL = avatarURL
    }
}

public struct Media: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case photo, video, gif }

    public var kind: Kind
    public var url: URL
    public var width: Double
    public var height: Double
    public var videoURL: URL?
    public var durationMs: Double?
    public var alt: String?

    public var aspectRatio: Double { height > 0 && width > 0 ? width / height : 16 / 9 }

    public init(kind: Kind, url: URL, width: Double, height: Double, videoURL: URL? = nil) {
        self.kind = kind
        self.url = url
        self.width = width
        self.height = height
        self.videoURL = videoURL
    }
}

public struct Link: Codable, Hashable, Sendable {
    public var url: URL
    public var display: String
    public var title: String?
    public var summary: String?
    public var imageURL: URL?

    public var host: String {
        let host = url.host() ?? display
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host.lowercased()
    }

    public init(url: URL, display: String, title: String? = nil) {
        self.url = url
        self.display = display
        self.title = title
    }
}

public final class Bookmark: Codable, Identifiable, @unchecked Sendable {
    public let id: String
    public let text: String
    public let createdAt: Double
    public let author: Author
    public let likes: Int
    public let media: [Media]
    public let links: [Link]
    public let quoted: Bookmark?

    public init(id: String, text: String, createdAt: Double = 0, author: Author, likes: Int = 0,
                media: [Media] = [], links: [Link] = [], quoted: Bookmark? = nil) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.author = author
        self.likes = likes
        self.media = media
        self.links = links
        self.quoted = quoted
    }

    public var date: Date { Date(timeIntervalSince1970: createdAt) }
    public var webURL: URL { URL(string: "https://x.com/\(author.username)/status/\(id)")! }
    public var isLongRead: Bool { text.count > 600 || links.contains { $0.url.path().contains("/article/") } }
    public var hasVideo: Bool { media.contains { $0.kind != .photo } }
    public var hasImage: Bool { media.contains { $0.kind == .photo } }
    public var hasLink: Bool { !links.isEmpty }

    public private(set) lazy var searchText: String = {
        let own = [text, author.name, "@" + author.username]
            + links.flatMap { [$0.url.absoluteString, $0.title ?? "", $0.summary ?? ""] }
        return (own + [quoted?.searchText ?? ""]).joined(separator: "\n").foldedForSearch
    }()

    private enum CodingKeys: String, CodingKey { case id, text, createdAt, author, likes, media, links, quoted }
}

public enum Progress: Int, Sendable { case none = 0, queued = 1, done = 2 }

/// What the user decided about a bookmark. A bookmark with no decision is in the Inbox.
public struct Curation: Equatable, Sendable {
    public var reading: Progress = .none
    public var sharing: Progress = .none
    public var people: Set<String> = []
    public var projects: Set<Int64> = []
    public var archived = false
    public var note = ""

    public init() {}

    public var isInbox: Bool { reading == .none && sharing == .none && projects.isEmpty && !archived }

    public mutating func queueShare(with person: String?) {
        if sharing == .done { people = [] }
        sharing = .queued
        if let person { people.insert(person) }
    }

    public mutating func cancelShare() {
        sharing = .none
        people = []
    }
}

public struct Project: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var colorIndex: Int
}

public extension String {
    var foldedForSearch: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
