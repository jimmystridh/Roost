import Foundation
import Testing
@testable import RoostCore

func temporaryDirectory() -> URL {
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

@MainActor
struct GapTests {
    private let everything = FakeSource(newestFirst: ["9", "8", "7", "6", "5", "4", "3", "2", "1"], pageSize: 4)

    private func libraryFromEarlierVersion(_ ids: [String]) throws -> URL {
        let directory = temporaryDirectory()
        let library = try Library(directory: directory)
        try library.append(ids.map { mark($0) }, cursor: nil)
        library.curate(["5"]) { $0.note = "keep me" }
        try Database(url: directory.appending(path: "library.sqlite")).run("DELETE FROM meta WHERE key = 'hasRestrictedPosts'")
        return directory
    }

    @Test func skippedBookmarksGetTheirPlaceBack() async throws {
        let directory = try libraryFromEarlierVersion(["8", "removed on X", "5", "4", "2"])
        let library = try Library(directory: directory)
        #expect(try await Syncer.sync(library, from: everything) { _ in } == 5)
        #expect(library.bookmarks.map(\.id) == ["9", "8", "7", "6", "removed on X", "5", "4", "3", "2", "1"])
        #expect(library.curation("5").note == "keep me")
        #expect(!library.mayHaveGaps)

        let reopened = try Library(directory: directory)
        #expect(reopened.bookmarks.map(\.id) == library.bookmarks.map(\.id))
        #expect(reopened.curation("5").note == "keep me")
        try reopened.prepend([mark("10")])
        #expect(try Library(directory: directory).bookmarks.first?.id == "10")
    }

    @Test func anInterruptedCheckChangesNothingAndRunsAgain() async throws {
        let library = try Library(directory: libraryFromEarlierVersion(["9", "8", "5", "2"]))
        var interrupted = everything
        interrupted.failsAtCursor = "8"
        await #expect(throws: SyncProblem.rateLimited) { try await Syncer.sync(library, from: interrupted) { _ in } }
        #expect(library.bookmarks.map(\.id) == ["9", "8", "5", "2"])
        #expect(library.mayHaveGaps)
        #expect(try await Syncer.sync(library, from: everything) { _ in } > 0)
        #expect(library.bookmarks.count == 9)
    }

    @Test func newLibrariesNeedNoCheck() async throws {
        let library = try Library(directory: temporaryDirectory())
        _ = try await Syncer.sync(library, from: everything) { _ in }
        #expect(!library.mayHaveGaps)
    }
}

struct DockingTests {
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1129)
    private let panel = CGSize(width: 500, height: 88)

    private func origin(below window: CGRect) -> CGPoint {
        Docking.origin(of: panel, below: window, sidebar: 200, gap: 8, within: screen)
    }

    @Test func sitsBelowTheListOfAWindowMeasuredFromTheTop() {
        let window = Docking.flipped(CGRect(x: 100, y: 117, width: 800, height: 900), primaryScreenHeight: 1169)
        #expect(window == CGRect(x: 100, y: 152, width: 800, height: 900))
        #expect(origin(below: window) == CGPoint(x: 350, y: 56))
    }

    @Test func staysOnScreenWhenThereIsNoRoom() {
        #expect(origin(below: CGRect(x: 1500, y: 20, width: 800, height: 900)) == CGPoint(x: 1300, y: 0))
        #expect(origin(below: CGRect(x: -700, y: 300, width: 800, height: 700)) == CGPoint(x: 0, y: 204))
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
