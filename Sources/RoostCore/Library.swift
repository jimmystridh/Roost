import Foundation

/// The whole collection, held in memory and written through to SQLite. Main-thread only.
public final class Library {
    public static let didChange = Notification.Name("RoostLibraryDidChange")

    /// Newest bookmark first.
    public private(set) var bookmarks: [Bookmark] = []
    public private(set) var projects: [Project] = []
    private var byID: [String: Bookmark] = [:]
    private var curations: [String: Curation] = [:]
    private var topPosition: Int64 = 0
    private var bottomPosition: Int64 = 0
    private let database: Database
    public private(set) var writeError: Error?

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = try Database(url: directory.appending(path: "library.sqlite"))
        try database.script("""
        CREATE TABLE IF NOT EXISTS bookmarks (id TEXT PRIMARY KEY, position INTEGER NOT NULL, payload BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS curations (
            bookmark_id TEXT PRIMARY KEY REFERENCES bookmarks(id) ON DELETE CASCADE,
            reading INTEGER NOT NULL, sharing INTEGER NOT NULL, archived INTEGER NOT NULL, note TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS projects (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, color INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS memberships (
            bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
            project_id INTEGER NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
            PRIMARY KEY (bookmark_id, project_id));
        CREATE TABLE IF NOT EXISTS recipients (
            bookmark_id TEXT NOT NULL REFERENCES bookmarks(id) ON DELETE CASCADE,
            person TEXT NOT NULL, PRIMARY KEY (bookmark_id, person));
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        """)
        try load()
    }

    private func load() throws {
        let decoder = JSONDecoder()
        var positions: [Int64] = []
        bookmarks = try database.rows("SELECT payload, position FROM bookmarks ORDER BY position DESC") {
            positions.append($0.int(1))
            return try decoder.decode(Bookmark.self, from: $0.data(0))
        }
        topPosition = positions.first ?? 0
        bottomPosition = positions.last ?? 0
        byID = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, $0) })
        projects = try database.rows("SELECT id, name, color FROM projects") {
            Project(id: $0.int(0), name: $0.text(1), colorIndex: Int($0.int(2)))
        }
        sortProjects()
        _ = try database.rows("SELECT bookmark_id, reading, sharing, archived, note FROM curations") {
            var curation = Curation()
            curation.reading = Progress(rawValue: Int($0.int(1))) ?? .none
            curation.sharing = Progress(rawValue: Int($0.int(2))) ?? .none
            curation.archived = $0.int(3) != 0
            curation.note = $0.text(4)
            curations[$0.text(0)] = curation
        }
        _ = try database.rows("SELECT bookmark_id, project_id FROM memberships") {
            curations[$0.text(0), default: Curation()].projects.insert($0.int(1))
        }
        _ = try database.rows("SELECT bookmark_id, person FROM recipients") {
            curations[$0.text(0), default: Curation()].people.insert($0.text(1))
        }
    }

    // MARK: Reading

    public func bookmark(_ id: String) -> Bookmark? { byID[id] }
    public func contains(_ id: String) -> Bool { byID[id] != nil }
    public func curation(_ id: String) -> Curation { curations[id] ?? Curation() }
    public func project(_ id: Int64) -> Project? { projects.first { $0.id == id } }

    public func snapshot(_ ids: [String]) -> [String: Curation] {
        Dictionary(uniqueKeysWithValues: Set(ids).map { ($0, curation($0)) })
    }

    /// Everyone something was ever queued for, most often first.
    public var people: [String] {
        var counts: [String: Int] = [:]
        curations.values.forEach { $0.people.forEach { counts[$0, default: 0] += 1 } }
        return counts.keys.sorted { (counts[$1]!, $0.lowercased()) < (counts[$0]!, $1.lowercased()) }
    }

    // MARK: Curating

    @discardableResult
    public func curate(_ ids: [String], _ change: (inout Curation) -> Void) -> [String: Curation] {
        let before = snapshot(ids)
        restore(before.mapValues { old in
            var new = old
            change(&new)
            return new
        })
        return before
    }

    public func restore(_ states: [String: Curation]) {
        let liveProjects = Set(projects.map(\.id))
        let changed = states
            .mapValues { state in
                var state = state
                state.projects.formIntersection(liveProjects)
                return state
            }
            .filter { byID[$0.key] != nil && curation($0.key) != $0.value }
        guard !changed.isEmpty else { return }
        persist {
            for (id, state) in changed { try write(state, for: id) }
        }
        curations.merge(changed) { $1 }
        announce()
    }

    private func write(_ state: Curation, for id: String) throws {
        try database.run("INSERT OR REPLACE INTO curations VALUES (?, ?, ?, ?, ?)", .text(id),
                         .int(Int64(state.reading.rawValue)), .int(Int64(state.sharing.rawValue)),
                         .int(state.archived ? 1 : 0), .text(state.note))
        try database.run("DELETE FROM memberships WHERE bookmark_id = ?", .text(id))
        for project in state.projects {
            try database.run("INSERT INTO memberships VALUES (?, ?)", .text(id), .int(project))
        }
        try database.run("DELETE FROM recipients WHERE bookmark_id = ?", .text(id))
        for person in state.people {
            try database.run("INSERT INTO recipients VALUES (?, ?)", .text(id), .text(person))
        }
    }

    // MARK: Projects

    @discardableResult
    public func createProject(named name: String) -> Project? {
        if let existing = projects.first(where: { $0.name.foldedForSearch == name.foldedForSearch }) { return existing }
        let color = (projects.map(\.colorIndex).max() ?? -1) + 1
        guard persist({ try database.run("INSERT INTO projects (name, color) VALUES (?, ?)", .text(name), .int(Int64(color))) })
        else { return nil }
        let project = Project(id: database.lastInsertID, name: name, colorIndex: color)
        projects.append(project)
        sortProjects()
        announce()
        return project
    }

    public func update(_ project: Project) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        persist {
            try database.run("UPDATE projects SET name = ?, color = ? WHERE id = ?",
                             .text(project.name), .int(Int64(project.colorIndex)), .int(project.id))
        }
        projects[index] = project
        sortProjects()
        announce()
    }

    public func deleteProject(_ id: Int64) {
        persist { try database.run("DELETE FROM projects WHERE id = ?", .int(id)) }
        projects.removeAll { $0.id == id }
        curations = curations.mapValues { state in
            var state = state
            state.projects.remove(id)
            return state
        }
        announce()
    }

    private func sortProjects() {
        projects.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Importing

    /// Adds bookmarks saved since the last sync. `newest` is ordered newest first.
    public func prepend(_ newest: [Bookmark]) throws {
        let fresh = unique(newest)
        let top = topPosition + Int64(fresh.count)
        try insert(fresh, meta: [:]) { top - Int64($0) }
        topPosition = top
        bookmarks.insert(contentsOf: fresh, at: 0)
        if !fresh.isEmpty { announce() }
    }

    /// Adds a page of history and remembers where to continue, atomically.
    public func append(_ older: [Bookmark], cursor: String?) throws {
        let fresh = unique(older)
        let first = bookmarks.isEmpty ? 0 : bottomPosition - 1
        var meta = ["backfillCursor": cursor ?? "", "backfillDone": cursor == nil ? "1" : "0"]
        if bookmarks.isEmpty { meta[Self.hasRestrictedPosts] = "1" }
        try insert(fresh, meta: meta) { first - Int64($0) }
        if !fresh.isEmpty { bottomPosition = first - Int64(fresh.count - 1) }
        bookmarks.append(contentsOf: fresh)
        if !fresh.isEmpty { announce() }
    }

    /// Adds what is missing from `history`, all bookmarks on X ordered newest first, in the place it has there.
    public func fillGaps(from history: [Bookmark]) throws {
        var missing: [String?: [Bookmark]] = [:]
        var lastKnown: String?
        for bookmark in history {
            if contains(bookmark.id) { lastKnown = bookmark.id } else { missing[lastKnown, default: []].append(bookmark) }
        }
        let added = Set(unique(history).map(\.id))
        var placed = Set<String>()
        let complete = (missing[nil, default: []] + bookmarks.flatMap { [$0] + missing[$0.id, default: []] }).filter { placed.insert($0.id).inserted }
        let encoder = JSONEncoder()
        try database.transaction {
            for (index, bookmark) in complete.enumerated() {
                let position = Int64(complete.count - index)
                if added.contains(bookmark.id) {
                    try insertRow(bookmark, at: position, encoder)
                } else {
                    try database.run("UPDATE bookmarks SET position = ? WHERE id = ?", .int(position), .text(bookmark.id))
                }
            }
            try writeMeta(Self.hasRestrictedPosts, "1")
        }
        bookmarks = complete
        byID = Dictionary(uniqueKeysWithValues: complete.map { ($0.id, $0) })
        topPosition = Int64(complete.count)
        bottomPosition = complete.isEmpty ? 0 : 1
        if !added.isEmpty { announce() }
    }

    private func insertRow(_ bookmark: Bookmark, at position: Int64, _ encoder: JSONEncoder) throws {
        try database.run("INSERT INTO bookmarks VALUES (?, ?, ?)", .text(bookmark.id), .int(position), .blob(try encoder.encode(bookmark)))
    }

    private func unique(_ incoming: [Bookmark]) -> [Bookmark] {
        var seen = Set<String>()
        return incoming.filter { byID[$0.id] == nil && seen.insert($0.id).inserted }
    }

    private func insert(_ fresh: [Bookmark], meta: [String: String], position: (Int) -> Int64) throws {
        let encoder = JSONEncoder()
        try database.transaction {
            for (index, bookmark) in fresh.enumerated() { try insertRow(bookmark, at: position(index), encoder) }
            for (key, value) in meta { try writeMeta(key, value) }
        }
        fresh.forEach { byID[$0.id] = $0 }
    }

    // MARK: Meta

    /// Imports used to skip posts with restrictions, such as limited replies. Set once a library was imported or checked without skipping any.
    private static let hasRestrictedPosts = "hasRestrictedPosts"
    public var mayHaveGaps: Bool { isBackfillComplete && !bookmarks.isEmpty && meta(Self.hasRestrictedPosts) != "1" }

    public var isBackfillComplete: Bool { meta("backfillDone") == "1" }
    public var backfillCursor: String? { meta("backfillCursor").flatMap { $0.isEmpty ? nil : $0 } }

    public var lastSync: Date? {
        get { meta("lastSync").flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) }
        set { persist { try writeMeta("lastSync", String(newValue?.timeIntervalSince1970 ?? 0)) } }
    }

    private func meta(_ key: String) -> String? {
        (try? database.rows("SELECT value FROM meta WHERE key = ?", .text(key)) { $0.text(0) })?.first
    }

    private func writeMeta(_ key: String, _ value: String) throws {
        try database.run("INSERT OR REPLACE INTO meta VALUES (?, ?)", .text(key), .text(value))
    }

    // MARK: Plumbing

    @discardableResult
    private func persist(_ body: () throws -> Void) -> Bool {
        do {
            try database.transaction(body)
            writeError = nil
            return true
        } catch {
            writeError = error
            return false
        }
    }

    private func announce() {
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
