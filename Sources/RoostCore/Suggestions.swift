import Foundation

public extension Library {
    /// Projects ordered by how much their contents resemble the given bookmarks.
    func suggestedProjects(for ids: [String]) -> [(project: Project, isStrong: Bool)] {
        let targets = ids.prefix(20).compactMap(bookmark)
        let wanted = targets.reduce(into: Set<String>()) { $0.formUnion($1.traits) }
        guard !wanted.isEmpty else { return projects.map { ($0, false) } }

        var members: [Int64: [Bookmark]] = [:]
        for bookmark in bookmarks where !ids.contains(bookmark.id) {
            curation(bookmark.id).projects.forEach { members[$0, default: []].append(bookmark) }
        }
        var frequency: [String: Int] = [:]
        let traits = members.mapValues { list in list.map(\.traits) }
        traits.values.joined().forEach { $0.forEach { frequency[$0, default: 0] += 1 } }

        let scored = projects.map { project -> (Project, Double) in
            let own = traits[project.id] ?? []
            var hits: [String: Int] = [:]
            own.forEach { $0.intersection(wanted).forEach { hits[$0, default: 0] += 1 } }
            var score = hits.reduce(0.0) { total, hit in
                let weight = hit.key.contains(":") ? 3.0 : 1.0
                return total + weight * Double(hit.value) / Double(frequency[hit.key]!) * log(1 + Double(hit.value))
            }
            if project.name.foldedForSearch.words.contains(where: wanted.contains) { score += 4 }
            return (project, score)
        }
        return scored.enumerated()
            .sorted { ($1.element.1, $0.offset) < ($0.element.1, $1.offset) }
            .map { ($0.element.0, $0.element.1 >= 2) }
    }
}

private let commonWords: Set<String> = [
    "about", "after", "again", "also", "because", "been", "before", "being", "could", "does", "doing", "dont", "even",
    "every", "from", "have", "here", "https", "http", "into", "just", "like", "made", "make", "more", "most", "much", "need",
    "only", "other", "over", "people", "really", "same", "should", "some", "than", "that", "their", "them", "then",
    "there", "these", "they", "thing", "things", "this", "those", "very", "want", "were", "what", "when", "where",
    "which", "while", "will", "with", "would", "your", "youre",
]

private extension String {
    var words: [String] {
        split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 3 && !commonWords.contains($0) }
    }
}

private extension Bookmark {
    var traits: Set<String> {
        let hosts = links.map(\.host).filter { $0 != "x.com" && $0 != "github.com" }.map { "host:" + $0 }
        return Set((text + " " + (quoted?.text ?? "")).foldedForSearch.words + hosts + ["by:" + author.username])
    }
}
