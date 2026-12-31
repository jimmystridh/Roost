import Foundation

public enum SyncProblem: LocalizedError, Equatable {
    case noLogin, accessDenied, keychainDenied, loginStalled, fetchStalled, signedOut, rateLimited, queryChanged, failed(String)

    public var errorDescription: String? {
        switch self {
        case .noLogin: "No X login found in Chrome, Firefox or Safari. Sign in to x.com in one of them, then sync again."
        case .keychainDenied: "Chrome’s X login is locked with a key in your keychain. Sync again, and choose Always Allow when macOS asks about “Chrome Safe Storage”."
        case .accessDenied: "macOS is keeping Roost from reading your browser’s X login. Allow it under Full Disk Access, then reopen Roost."
        case .loginStalled: "macOS didn’t answer when Roost asked to read your browser’s X login. Answer any permission prompt that’s open, or restart your Mac, then sync again."
        case .fetchStalled: "X stopped responding. Check your connection, then sync again."
        case .signedOut: "X didn’t accept the login. Open x.com in your browser, sign in, then sync again."
        case .rateLimited: "X is rate-limiting requests. Try again in about 15 minutes; sync continues where it stopped."
        case .queryChanged: "X has changed how bookmarks are fetched, so Roost needs an update. Your library still works."
        case .failed(let message): "Couldn’t fetch bookmarks: \(message)"
        }
    }
}

public struct BookmarkPage: Sendable {
    public var bookmarks: [Bookmark]
    public var nextCursor: String?

    public init(bookmarks: [Bookmark], nextCursor: String?) {
        self.bookmarks = bookmarks
        self.nextCursor = nextCursor
    }
}

public protocol BookmarkSource {
    func pages(from cursor: String?) -> AsyncThrowingStream<BookmarkPage, Error>
}

public enum Syncer {
    /// Picks up anything new, then continues importing history if that was never finished.
    @MainActor
    public static func sync(_ library: Library, from source: BookmarkSource, progress: @MainActor (Int) -> Void) async throws -> Int {
        let startCount = library.bookmarks.count
        if library.mayHaveGaps {
            try await fillGaps(library, from: source)
        } else if !library.bookmarks.isEmpty {
            try await fetchNew(library, from: source)
        }
        if !library.isBackfillComplete {
            for try await page in source.pages(from: library.backfillCursor) {
                try library.append(page.bookmarks, cursor: page.nextCursor)
                progress(library.bookmarks.count - startCount)
            }
        }
        try Task.checkCancellation()
        library.lastSync = Date()
        return library.bookmarks.count - startCount
    }

    /// Reads everything on X once, which finds new bookmarks as well.
    @MainActor
    private static func fillGaps(_ library: Library, from source: BookmarkSource) async throws {
        var history: [Bookmark] = []
        for try await page in source.pages(from: nil) { history += page.bookmarks }
        try Task.checkCancellation()
        try library.fillGaps(from: history)
    }

    /// Stored in one go, so an interrupted run leaves no gap between new and known bookmarks.
    @MainActor
    private static func fetchNew(_ library: Library, from source: BookmarkSource) async throws {
        var fresh: [Bookmark] = []
        for try await page in source.pages(from: nil) {
            let unseen = page.bookmarks.filter { !library.contains($0.id) }
            fresh += unseen
            if unseen.count < page.bookmarks.count || page.bookmarks.isEmpty { break }
        }
        try Task.checkCancellation()
        try library.prepend(fresh)
    }
}
