import Foundation
import Testing
@testable import RoostCore

private func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "roost-\(UUID().uuidString)")
}

private func mark(_ id: String, _ text: String = "", by author: String = "ada", likes: Int = 0, links: [Link] = []) -> Bookmark {
    Bookmark(id: id, text: text, author: Author(username: author, name: author), likes: likes, links: links)
}

private struct FakeSource: BookmarkSource {
    var newestFirst: [String]
    var pageSize = 2
    var failsAtCursor: String?

    func pages(from cursor: String?) -> AsyncThrowingStream<BookmarkPage, Error> {
        AsyncThrowingStream { continuation in
            var start = cursor.flatMap(Int.init) ?? 0
            while true {
                if failsAtCursor == String(start) { return continuation.finish(throwing: SyncProblem.rateLimited) }
                let end = min(start + pageSize, newestFirst.count)
                let isLast = end == newestFirst.count
                continuation.yield(BookmarkPage(bookmarks: newestFirst[start..<end].map { mark($0) }, nextCursor: isLast ? nil : String(end)))
                if isLast { return continuation.finish() }
                start = end
            }
        }
    }
}

@MainActor
struct LibraryTests {
    @Test func inboxIsWhateverHasNoDecision() throws {
        let library = try Library(directory: temporaryDirectory())
        try library.append([mark("1"), mark("2")], cursor: nil)
        library.curate(["1"]) { $0.reading = .queued }
        #expect(library.results(in: .inbox).map(\.id) == ["2"])
        library.curate(["1"]) { $0.reading = .none }
        #expect(library.count(in: .inbox) == 2)
        library.curate(["1"]) { $0.note = "only a note" }
        #expect(library.count(in: .inbox) == 2)
    }

    @Test func decisionsOverlapAndSurviveReopening() throws {
        let directory = temporaryDirectory()
        var projectID: Int64 = 0
        do {
            let library = try Library(directory: directory)
            try library.append([mark("1"), mark("2")], cursor: nil)
            let project = try #require(library.createProject(named: "Synth"))
            projectID = project.id
            library.curate(["1"]) {
                $0.reading = .queued
                $0.queueShare(with: "Anna")
                $0.projects.insert(project.id)
                $0.note = "för senare"
            }
        }
        let reopened = try Library(directory: directory)
        for scope in [Scope.reading, .sharing, .person("Anna"), .project(projectID)] {
            #expect(reopened.results(in: scope).map(\.id) == ["1"])
        }
        #expect(reopened.curation("1").note == "för senare")
        #expect(reopened.people == ["Anna"])
        #expect(reopened.bookmarks.map(\.id) == ["1", "2"])
    }

    @Test func snapshotsUndoBulkChanges() throws {
        let library = try Library(directory: temporaryDirectory())
        try library.append([mark("1"), mark("2")], cursor: nil)
        library.curate(["1"]) { $0.reading = .queued }
        let before = library.curate(["1", "2"]) { $0.archived = true; $0.reading = .done }
        library.restore(before)
        #expect(library.curation("1").reading == .queued)
        #expect(library.curation("2").isInbox)
    }

    @Test func deletingAProjectReturnsItsBookmarksToTheInbox() throws {
        let directory = temporaryDirectory()
        let library = try Library(directory: directory)
        try library.append([mark("1")], cursor: nil)
        let project = try #require(library.createProject(named: "Synth"))
        #expect(library.createProject(named: "synth") == project)
        let before = library.snapshot(["1"])
        let filed = library.curate(["1"]) { $0.projects.insert(project.id) }
        #expect(filed == before)
        let withProject = library.snapshot(["1"])
        library.deleteProject(project.id)
        #expect(library.count(in: .inbox) == 1)
        library.restore(withProject)
        #expect(library.writeError == nil)
        #expect(library.count(in: .inbox) == 1)
        #expect(try Library(directory: directory).count(in: .inbox) == 1)
    }

    @Test func projectSuggestionsFollowContent() throws {
        let library = try Library(directory: temporaryDirectory())
        try library.append([mark("1", "analog synthesizer oscillator", by: "bob"), mark("2", "sourdough hydration", by: "eve"),
                            mark("3", "building a synthesizer filter", by: "bob")], cursor: nil)
        let bread = try #require(library.createProject(named: "Bread"))
        let synth = try #require(library.createProject(named: "Music gear"))
        library.curate(["1"]) { $0.projects.insert(synth.id) }
        library.curate(["2"]) { $0.projects.insert(bread.id) }
        let suggestions = library.suggestedProjects(for: ["3"])
        #expect(suggestions.map(\.project) == [synth, bread])
        #expect(suggestions.map(\.isStrong) == [true, false])
    }

    @Test func markdownIncludesNotesAndLinks() throws {
        let library = try Library(directory: temporaryDirectory())
        try library.append([mark("1", "a\n\nb", links: [Link(url: URL(string: "https://a.dev")!, display: "a.dev")])], cursor: nil)
        library.curate(["1"]) { $0.note = "why" }
        let text = Markdown.document(title: "T", bookmarks: library.bookmarks, library: library)
        #expect(text.contains("why\n\n> a\n>\n> b\n\n- [a.dev](https://a.dev)"))
        #expect(text.contains("https://x.com/ada/status/1"))
    }
}

@MainActor
struct SearchTests {
    @Test func combinesTermsAuthorsAndKinds() {
        let swift = mark("1", "Smörgås in Swift", by: "Ada", links: [Link(url: URL(string: "https://swift.org")!, display: "swift.org")])
        func hits(_ query: String, note: String = "") -> Bool {
            var curation = Curation()
            curation.note = note
            return SearchQuery(query).matches(swift, curation)
        }
        #expect(hits("smorgas swift"))
        #expect(hits("from:@ada has:link"))
        #expect(hits("\"in swift\""))
        #expect(!hits("\"swift in\""))
        #expect(!hits("from:bob"))
        #expect(!hits("has:video"))
        #expect(hits("gift has:note", note: "Gift idea"))
        #expect(!hits("has:note"))
    }

    @Test func ordersResults() throws {
        let library = try Library(directory: temporaryDirectory())
        try library.append([mark("1", by: "a", likes: 1), mark("2", by: "b", likes: 9), mark("3", by: "b", likes: 5)], cursor: nil)
        func ids(_ order: Order, seed: UInt64 = 0) -> [String] { library.results(in: .all, order: order, seed: seed).map(\.id) }
        #expect(ids(.oldest) == ["3", "2", "1"])
        #expect(ids(.mostLiked) == ["2", "3", "1"])
        #expect(ids(.author) == ["2", "3", "1"])
        #expect(ids(.shuffled, seed: 7) == ids(.shuffled, seed: 7))
    }
}

@MainActor
struct SyncTests {
    @Test func laterSyncsAddNewBookmarksOnTop() async throws {
        let library = try Library(directory: temporaryDirectory())
        #expect(try await Syncer.sync(library, from: FakeSource(newestFirst: ["3", "2", "1"])) { _ in } == 3)
        #expect(try await Syncer.sync(library, from: FakeSource(newestFirst: ["6", "5", "4", "3", "2", "1"])) { _ in } == 3)
        #expect(library.bookmarks.map(\.id) == ["6", "5", "4", "3", "2", "1"])
        #expect(library.lastSync != nil)
    }

    @Test func interruptedImportResumesWithoutGaps() async throws {
        let directory = temporaryDirectory()
        do {
            let library = try Library(directory: directory)
            await #expect(throws: SyncProblem.rateLimited) {
                try await Syncer.sync(library, from: FakeSource(newestFirst: ["5", "4", "3", "2", "1"], failsAtCursor: "2")) { _ in }
            }
            #expect(library.bookmarks.map(\.id) == ["5", "4"])
        }
        let reopened = try Library(directory: directory)
        _ = try await Syncer.sync(reopened, from: FakeSource(newestFirst: ["5", "4", "3", "2", "1"])) { _ in }
        #expect(reopened.bookmarks.map(\.id) == ["5", "4", "3", "2", "1"])
        #expect(try Library(directory: directory).bookmarks.map(\.id) == ["5", "4", "3", "2", "1"])
    }

    @Test func failedCatchUpStoresNothing() async throws {
        let library = try Library(directory: temporaryDirectory())
        _ = try await Syncer.sync(library, from: FakeSource(newestFirst: ["1"])) { _ in }
        await #expect(throws: SyncProblem.rateLimited) {
            try await Syncer.sync(library, from: FakeSource(newestFirst: ["5", "4", "3", "2", "1"], failsAtCursor: "2")) { _ in }
        }
        #expect(library.bookmarks.map(\.id) == ["1"])
    }
}

struct BridgeTests {
    private let blockForever = "Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0);"
    private let loginReady = #"require('fs').writeSync(1, '{"type":"login-ready"}\n');"#
    private let lastPage = #"require('fs').writeSync(1, '{"type":"page","bookmarks":[],"nextCursor":null}\n');"#

    private func run(_ script: String, loginLimit: Duration = .seconds(20), pageLimit: Duration = .seconds(20)) async throws -> Int {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bridge = directory.appending(path: "bridge.cjs")
        try script.write(to: bridge, atomically: true, encoding: .utf8)
        var source = BirdSource(birdDirectory: directory, bridgeScript: bridge, cacheDirectory: directory, chromeProfile: nil)
        source.loginLimit = loginLimit
        source.pageLimit = pageLimit
        var pages = 0
        for try await _ in source.pages(from: nil) { pages += 1 }
        return pages
    }

    @Test func reportsWhenTheLoginIsNeverRead() async {
        await #expect(throws: SyncProblem.loginStalled) { try await run(blockForever, loginLimit: .seconds(1)) }
    }

    @Test func reportsWhenXStopsResponding() async {
        await #expect(throws: SyncProblem.fetchStalled) { try await run(loginReady + blockForever, pageLimit: .seconds(1)) }
    }

    @Test func readsPagesAfterTheLogin() async throws {
        #expect(try await run(loginReady + lastPage) == 1)
    }

    @Test func cancellingStopsABlockedBridge() async throws {
        let marker = temporaryDirectory()
        let script = "require('fs').writeFileSync('\(marker.path)', String(process.pid));" + blockForever
        let sync = Task { try await run(script) }
        var pid: pid_t?
        for _ in 0..<200 where pid == nil {
            try await Task.sleep(for: .milliseconds(50))
            pid = (try? String(contentsOf: marker, encoding: .utf8)).flatMap(pid_t.init)
        }
        let bridge = try #require(pid)
        sync.cancel()
        for _ in 0..<100 where kill(bridge, 0) == 0 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(kill(bridge, 0) == -1)
    }
}

struct MasonryTests {
    @Test func fillsShortestColumnAndNavigatesSpatially() {
        let layout = Masonry(heights: [100, 50, 50, 80], width: 220, columns: 2, spacing: 10, inset: 5)
        #expect(layout.frames.map(\.minX) == [5, 115, 115, 5])
        #expect(layout.contentHeight == 200)
        #expect(layout.neighbor(of: 0, .right) == 1)
        #expect(layout.neighbor(of: 0, .down) == 3)
        #expect(layout.neighbor(of: 2, .up) == 1)
        #expect(layout.neighbor(of: 1, .right) == nil)
    }
}
