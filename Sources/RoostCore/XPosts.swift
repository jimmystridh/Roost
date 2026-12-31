import Foundation

/// Loosely typed JSON: X changes its responses often, and one odd field shouldn't cost a whole page.
struct JSON {
    private let value: Any?

    init(_ value: Any?) { self.value = value }
    init(data: Data) throws { value = try JSONSerialization.jsonObject(with: data) }

    subscript(_ key: String) -> JSON { JSON((value as? [String: Any])?[key]) }

    var exists: Bool { value != nil && !(value is NSNull) }
    var string: String? { value as? String }
    var number: Double? { (value as? NSNumber)?.doubleValue }
    var url: URL? { string.flatMap { $0.isEmpty ? nil : URL(string: $0) } }
    var array: [JSON] { (value as? [Any] ?? []).map(JSON.init) }
}

extension BookmarkPage {
    /// Nil when the answer holds no bookmark timeline at all.
    init?(_ answer: JSON, after cursor: String?) {
        let instructions = answer["data"]["bookmark_timeline_v2"]["timeline"]["instructions"]
        guard instructions.exists else { return nil }
        let contents = instructions.array.flatMap { $0["entries"].array }.map { $0["content"] }
        let posts = contents
            .flatMap { content in [content] + content["items"].array.map { $0["item"] } }
            .map { $0["itemContent"]["tweet_results"]["result"] }
            .filter(\.exists)
        let bottom = contents.first { $0["cursorType"].string == "Bottom" }?["value"].string
        let isLast = posts.isEmpty || bottom == cursor || bottom?.isEmpty == true
        self.init(bookmarks: posts.compactMap { Bookmark(post: $0) }, nextCursor: isLast ? nil : bottom)
    }
}

extension Bookmark {
    /// Nil for posts that are deleted or not visible to you.
    convenience init?(post wrapped: JSON, includesQuote: Bool = true) {
        let post = wrapped["tweet"].exists ? wrapped["tweet"] : wrapped
        let user = post["core"]["user_results"]["result"]
        guard let id = post["rest_id"].string, let username = user["legacy"]["screen_name"].string ?? user["core"]["screen_name"].string else { return nil }

        let legacy = post["legacy"]
        let note = post["note_tweet"]["note_tweet_results"]["result"]
        let quoted = includesQuote ? Bookmark(post: post["quoted_status_result"]["result"], includesQuote: false) : nil
        let extendedMedia = legacy["extended_entities"]["media"].array
        let media = extendedMedia.isEmpty ? legacy["entities"]["media"].array : extendedMedia
        let links = (legacy["entities"]["urls"].array + note["entity_set"]["urls"].array)
        let pointsAtQuote = { (link: JSON) in quoted.map { link["expanded_url"].string?.contains("/status/\($0.id)") ?? false } ?? false }

        self.init(
            id: id,
            text: Self.text(of: post, note: note, media: media, links: links, isQuote: pointsAtQuote),
            createdAt: legacy["created_at"].string.flatMap(Self.dateFormat.date)?.timeIntervalSince1970 ?? 0,
            author: Author(username: username, name: user["legacy"]["name"].string ?? user["core"]["name"].string ?? username,
                           avatarURL: user["legacy"]["profile_image_url_https"].url ?? user["avatar"]["image_url"].url),
            likes: Int(legacy["favorite_count"].number ?? 0),
            media: media.compactMap(Media.init),
            links: Self.links(links.filter { !pointsAtQuote($0) }, card: post["card"]),
            quoted: quoted
        )
    }

    private static let dateFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
        return format
    }()

    private static func text(of post: JSON, note: JSON, media: [JSON], links: [JSON], isQuote: (JSON) -> Bool) -> String {
        let article = post["article"]["article_results"]["result"]
        if let title = article["title"].string, !title.isEmpty {
            return [title, article["plain_text"].string ?? article["preview_text"].string].compactMap { $0 }.joined(separator: "\n\n")
        }
        var text = (note["text"].string ?? post["legacy"]["full_text"].string ?? "").decodingEntities
        for item in media { text = text.replacingOccurrences(of: item["url"].string ?? "", with: "") }
        for link in links {
            guard let short = link["url"].string else { continue }
            text = text.replacingOccurrences(of: short, with: isQuote(link) ? "" : link["expanded_url"].string ?? short)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func links(_ entities: [JSON], card: JSON) -> [Link] {
        let values = Dictionary(card["legacy"]["binding_values"].array.compactMap { entry in entry["key"].string.map { ($0, entry["value"]) } }) { first, _ in first }
        let cardURL = values["card_url"]?["string_value"].string ?? card["rest_id"].string
        var seen = Set<URL>()
        return entities.compactMap { entity in
            guard let url = entity["expanded_url"].url, seen.insert(url).inserted else { return nil }
            var link = Link(url: url, display: entity["display_url"].string ?? url.absoluteString)
            if let cardURL, entity["url"].string == cardURL {
                link.title = values["title"]?["string_value"].string
                link.summary = values["description"]?["string_value"].string
                link.imageURL = values["thumbnail_image_large"]?["image_value"]["url"].url ?? values["thumbnail_image"]?["image_value"]["url"].url
            }
            return link
        }
    }
}

private extension Media {
    private static let maximumBitrate = 2_500_000.0

    init?(_ item: JSON) {
        guard let url = item["media_url_https"].url else { return nil }
        let original = item["original_info"], large = item["sizes"]["large"]
        self.init(kind: ["photo": .photo, "animated_gif": .gif][item["type"].string ?? ""] ?? .video, url: url,
                  width: original["width"].number ?? large["w"].number ?? 16, height: original["height"].number ?? large["h"].number ?? 9,
                  videoURL: Self.playableVideo(item["video_info"]["variants"].array))
        durationMs = item["video_info"]["duration_millis"].number
        alt = item["ext_alt_text"].string
    }

    private static func playableVideo(_ variants: [JSON]) -> URL? {
        let bitrate = { (variant: JSON) in variant["bitrate"].number ?? 0 }
        let bestFirst = variants.filter { $0["content_type"].string == "video/mp4" && $0["url"].url != nil }.sorted { bitrate($0) > bitrate($1) }
        return (bestFirst.first { bitrate($0) <= maximumBitrate } ?? bestFirst.last)?["url"].url
    }
}

private extension String {
    /// `&amp;` goes last, so text that was escaped twice is only unescaped once.
    var decodingEntities: String {
        [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]
            .reduce(self) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}
