import Foundation

public enum SyncProblem: LocalizedError, Equatable {
    case nodeMissing, birdMissing(String), noLogin(String), accessDenied, loginStalled, fetchStalled, signedOut, rateLimited, failed(String)

    init(code: String, message: String) {
        switch code {
        case "bird-missing": self = .birdMissing(message)
        case "no-login": self = .noLogin(message)
        case "access-denied": self = .accessDenied
        case "signed-out": self = .signedOut
        case "rate-limited": self = .rateLimited
        default: self = .failed(message)
        }
    }

    public var errorDescription: String? {
        switch self {
        case .nodeMissing: "Node.js wasn’t found. bird needs it to run."
        case .birdMissing(let message): message + " Choose its folder in Settings."
        case .noLogin(let reason): "Couldn’t read your X login. \(reason)"
        case .accessDenied: "macOS is keeping Roost from reading your browser’s X login. Allow it under Full Disk Access, then reopen Roost."
        case .loginStalled: "macOS didn’t answer when Roost asked to read your browser’s X login. Answer any permission prompt that’s open, or restart your Mac, then sync again."
        case .fetchStalled: "X stopped responding. Check your connection, then sync again."
        case .signedOut: "X didn’t accept the login. Open x.com in Chrome, sign in, then sync again."
        case .rateLimited: "X is rate-limiting requests. Try again in about 15 minutes; sync continues where it stopped."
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

/// Node can't time itself out while macOS holds a file open request, so the bridge is watched from here.
private final class StallWatch: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var timer: Task<Void, Never>?
    private var stalled: SyncProblem?

    init(_ process: Process) { self.process = process }

    var problem: SyncProblem? { lock.withLock { stalled } }

    func expectOutput(within limit: Duration, orFail problem: SyncProblem) {
        lock.withLock {
            timer?.cancel()
            timer = Task.detached { [weak self] in
                try? await Task.sleep(for: limit)
                self?.expire(problem)
            }
        }
    }

    func stop() { lock.withLock { timer?.cancel() } }

    private func expire(_ problem: SyncProblem) {
        lock.withLock {
            guard !Task.isCancelled else { return }
            stalled = problem
            if process.isRunning { process.terminate() }
        }
    }
}

public struct BirdSource: BookmarkSource {
    public var birdDirectory: URL
    public var bridgeScript: URL
    public var cacheDirectory: URL
    public var chromeProfile: String?
    var loginLimit = Duration.seconds(60)
    var pageLimit = Duration.seconds(120)

    public init(birdDirectory: URL, bridgeScript: URL, cacheDirectory: URL, chromeProfile: String?) {
        self.birdDirectory = birdDirectory
        self.bridgeScript = bridgeScript
        self.cacheDirectory = cacheDirectory
        self.chromeProfile = chromeProfile
    }

    private struct Message: Decodable {
        var type: String
        var bookmarks: [Bookmark]?
        var nextCursor: String?
        var code: String?
        var message: String?
    }

    /// Apps launched from Finder don't inherit the shell's PATH, so look where Node is usually installed.
    static func locateNode() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            URL(filePath: "/opt/homebrew/bin/node"), URL(filePath: "/usr/local/bin/node"),
            home.appending(path: ".local/share/fnm/aliases/default/bin/node"), home.appending(path: ".volta/bin/node"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func pages(from cursor: String?) -> AsyncThrowingStream<BookmarkPage, Error> {
        AsyncThrowingStream { continuation in
            guard let node = Self.locateNode() else { return continuation.finish(throwing: SyncProblem.nodeMissing) }
            let process = Process()
            process.executableURL = node
            process.arguments = [bridgeScript.path, birdDirectory.path] + (cursor.map { [$0] } ?? [])
            var environment = ProcessInfo.processInfo.environment
            environment["BIRD_QUERY_IDS_CACHE"] = cacheDirectory.appending(path: "query-ids.json").path
            environment["ROOST_CHROME_PROFILE"] = chromeProfile
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice

            let watch = StallWatch(process)
            let (loginLimit, pageLimit) = (loginLimit, pageLimit)

            let reader = Task.detached {
                defer { watch.stop() }
                do {
                    try process.run()
                    watch.expectOutput(within: loginLimit, orFail: .loginStalled)
                    let decoder = JSONDecoder()
                    for try await line in output.fileHandleForReading.bytes.lines {
                        let message = try decoder.decode(Message.self, from: Data(line.utf8))
                        watch.expectOutput(within: pageLimit, orFail: .fetchStalled)
                        if message.type == "login-ready" { continue }
                        guard message.type == "page" else {
                            throw SyncProblem(code: message.code ?? "", message: message.message ?? "unknown error")
                        }
                        continuation.yield(BookmarkPage(bookmarks: message.bookmarks ?? [], nextCursor: message.nextCursor))
                    }
                    process.waitUntilExit()
                    if let problem = watch.problem { throw problem }
                    let crashed = process.terminationStatus != 0 && !Task.isCancelled
                    continuation.finish(throwing: crashed ? SyncProblem.failed("bird stopped unexpectedly") : nil)
                } catch {
                    if process.isRunning { process.terminate() }
                    continuation.finish(throwing: watch.problem ?? error)
                }
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
                reader.cancel()
            }
        }
    }
}

public enum Syncer {
    /// Picks up anything new, then continues importing history if that was never finished.
    @MainActor
    public static func sync(_ library: Library, from source: BookmarkSource, progress: @MainActor (Int) -> Void) async throws -> Int {
        let startCount = library.bookmarks.count
        if !library.bookmarks.isEmpty { try await fetchNew(library, from: source) }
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
