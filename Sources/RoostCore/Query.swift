import Foundation

public enum Scope: Hashable, Sendable {
    case inbox, reading, sharing, person(String), project(Int64), all, finished

    public func includes(_ curation: Curation) -> Bool {
        switch self {
        case .inbox: curation.isInbox
        case .reading: curation.reading == .queued
        case .sharing: curation.sharing == .queued
        case .person(let name): curation.sharing == .queued && curation.people.contains(name)
        case .project(let id): curation.projects.contains(id)
        case .all: true
        case .finished: curation.archived || curation.reading == .done || curation.sharing == .done
        }
    }
}

public enum Kind: String, CaseIterable, Sendable {
    case video, image, link, long

    func matches(_ bookmark: Bookmark) -> Bool {
        switch self {
        case .video: bookmark.hasVideo
        case .image: bookmark.hasImage
        case .link: bookmark.hasLink
        case .long: bookmark.isLongRead
        }
    }
}

public enum Order: Int, CaseIterable, Sendable { case newest, oldest, mostLiked, author, shuffled }

/// Free text plus `from:name`, `has:video|image|link|note` and `is:long`.
public struct SearchQuery: Equatable, Sendable {
    public private(set) var terms: [String] = []
    public private(set) var authors: [String] = []
    public private(set) var kinds: Set<Kind> = []
    public private(set) var needsNote = false

    public init(_ input: String) {
        for token in Self.tokens(input.foldedForSearch) {
            if token.hasPrefix("from:"), token.count > 5 {
                authors.append(token.dropFirst(5).trimmingCharacters(in: ["@"]))
            } else if token == "has:note" {
                needsNote = true
            } else if token.hasPrefix("has:") || token.hasPrefix("is:"),
                      let kind = Kind(rawValue: String(token.split(separator: ":").last ?? "")) {
                kinds.insert(kind)
            } else {
                terms.append(token)
            }
        }
    }

    public func matches(_ bookmark: Bookmark, _ curation: Curation) -> Bool {
        guard kinds.allSatisfy({ $0.matches(bookmark) }), !needsNote || !curation.note.isEmpty else { return false }
        if !authors.isEmpty {
            let username = bookmark.author.username.lowercased()
            guard authors.contains(where: { username.hasPrefix($0) }) else { return false }
        }
        guard !terms.isEmpty else { return true }
        let note = curation.note.isEmpty ? "" : curation.note.foldedForSearch
        return terms.allSatisfy { bookmark.searchText.contains($0) || note.contains($0) }
    }

    /// Splits on spaces while keeping "quoted phrases" together.
    private static func tokens(_ input: String) -> [String] {
        input.split(separator: "\"", omittingEmptySubsequences: false).enumerated().flatMap { index, part in
            index.isMultiple(of: 2) ? part.split(whereSeparator: \.isWhitespace).map(String.init) : (part.isEmpty ? [] : [String(part)])
        }
    }
}

public extension Library {
    func results(in scope: Scope, search: String = "", kinds: Set<Kind> = [], order: Order = .newest, seed: UInt64 = 0) -> [Bookmark] {
        let query = SearchQuery(search)
        let found = bookmarks.filter { bookmark in
            let state = curation(bookmark.id)
            return scope.includes(state) && kinds.allSatisfy { $0.matches(bookmark) } && query.matches(bookmark, state)
        }
        switch order {
        case .newest: return found
        case .oldest: return found.reversed()
        case .mostLiked: return found.sorted { $0.likes > $1.likes }
        case .author:
            var counts: [String: Int] = [:]
            found.forEach { counts[$0.author.username, default: 0] += 1 }
            return found.enumerated().sorted { left, right in
                let (a, b) = (left.element.author.username, right.element.author.username)
                return a == b ? left.offset < right.offset : (counts[b]!, a) < (counts[a]!, b)
            }.map(\.element)
        case .shuffled:
            return found.map { ($0, Self.scramble($0.id, seed)) }.sorted { $0.1 < $1.1 }.map(\.0)
        }
    }

    func count(in scope: Scope) -> Int { bookmarks.lazy.filter { scope.includes(self.curation($0.id)) }.count }

    /// Stable for a given seed, so filing one card doesn't reshuffle the rest.
    private static func scramble(_ id: String, _ seed: UInt64) -> UInt64 {
        id.utf8.reduce(seed ^ 0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}
