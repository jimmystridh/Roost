import Foundation

public enum Markdown {
    public static func document(title: String, bookmarks: [Bookmark], library: Library) -> String {
        "# \(title)\n\n" + bookmarks.map { entry($0, note: library.curation($0.id).note) }.joined(separator: "\n\n---\n\n") + "\n"
    }

    static func entry(_ bookmark: Bookmark, note: String) -> String {
        let day = bookmark.date.formatted(.iso8601.year().month().day())
        var parts = ["**[\(bookmark.author.name) (@\(bookmark.author.username))](\(bookmark.webURL.absoluteString))** · \(day)"]
        if !note.isEmpty { parts.append(note) }
        parts.append(quote(bookmark.text))
        if let quoted = bookmark.quoted { parts.append(quote("@\(quoted.author.username): \(quoted.text)", depth: 2)) }
        let links = bookmark.links.map { "- [\($0.title ?? $0.display)](\($0.url.absoluteString))" }
        if !links.isEmpty { parts.append(links.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    private static func quote(_ text: String, depth: Int = 1) -> String {
        let marker = String(repeating: ">", count: depth)
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? marker : "\(marker) \($0)" }.joined(separator: "\n")
    }
}
