import Foundation
import Testing
@testable import RoostCore

private func json(_ object: Any) -> JSON { JSON(object) }

struct PostTests {
    private func post(_ id: String, _ legacy: [String: Any], _ extra: [String: Any] = [:]) -> [String: Any] {
        let user = ["user_results": ["result": ["legacy": ["screen_name": "ada", "name": "Ada"]]]]
        let defaults: [String: Any] = ["created_at": "Mon Dec 21 20:31:59 +0000 2026", "full_text": ""]
        return ["rest_id": id, "core": user, "legacy": defaults.merging(legacy) { $1 }].merging(extra) { $1 }
    }

    private func link(_ short: String, _ expanded: String) -> [String: Any] {
        ["urls": [["url": short, "expanded_url": expanded, "display_url": String(expanded.dropFirst(8))]]]
    }

    @Test func expandsLinksStripsMediaLinksAndDecodesEntities() throws {
        let bookmark = try #require(Bookmark(post: json(post("1", [
            "full_text": "a &amp; b &amp;lt; https://t.co/x https://t.co/pic",
            "entities": link("https://t.co/x", "https://example.com/a"),
            "extended_entities": ["media": [["type": "photo", "url": "https://t.co/pic", "media_url_https": "https://pbs.twimg.com/a.jpg",
                                             "original_info": ["width": 10, "height": 20], "ext_alt_text": "A cat"]]],
            "favorite_count": 7,
        ]))))
        #expect(bookmark.text == "a & b &lt; https://example.com/a")
        #expect(bookmark.links.map(\.display) == ["example.com/a"])
        #expect(bookmark.media.map(\.height) == [20])
        #expect(bookmark.media.first?.alt == "A cat")
        #expect(bookmark.createdAt == 1_797_885_119)
        #expect(bookmark.likes == 7)
        #expect(bookmark.author == Author(username: "ada", name: "Ada"))
    }

    @Test func prefersTheLongFormTextAndItsOwnLinks() throws {
        let note = ["text": "long https://t.co/n", "entity_set": link("https://t.co/n", "https://note.dev")] as [String: Any]
        let bookmark = try #require(Bookmark(post: json(post("1", ["full_text": "short…"], ["note_tweet": ["note_tweet_results": ["result": note]]]))))
        #expect(bookmark.text == "long https://note.dev")
        #expect(bookmark.links.map(\.url.absoluteString) == ["https://note.dev"])
    }

    @Test func articlesShowTheirTitleAndText() throws {
        let article = ["article_results": ["result": ["title": "On roosts", "plain_text": "Birds sleep."]]]
        #expect(try #require(Bookmark(post: json(post("1", ["full_text": "https://t.co/a"], ["article": article])))).text == "On roosts\n\nBirds sleep.")
    }

    @Test func quotedPostIsNestedAndItsLinkRemoved() throws {
        let quoted = ["quoted_status_result": ["result": ["tweet": post("2", ["full_text": "inner"])]]]
        let bookmark = try #require(Bookmark(post: json(post("1", [
            "full_text": "look https://t.co/q", "entities": link("https://t.co/q", "https://x.com/ada/status/2"),
        ], quoted))))
        #expect(bookmark.text == "look")
        #expect(bookmark.quoted?.text == "inner")
        #expect(bookmark.links.isEmpty)
    }

    @Test func cardDetailsGoToTheMatchingLink() throws {
        let values: [[String: Any]] = [["key": "title", "value": ["string_value": "Repo"]],
                                       ["key": "thumbnail_image", "value": ["image_value": ["url": "https://pbs.twimg.com/c.jpg"]]]]
        let bookmark = try #require(Bookmark(post: json(post("1", [
            "full_text": "https://t.co/c", "entities": link("https://t.co/c", "https://repo.dev"),
        ], ["card": ["rest_id": "https://t.co/c", "legacy": ["binding_values": values]]]))))
        #expect(bookmark.links.first?.title == "Repo")
        #expect(bookmark.links.first?.imageURL?.lastPathComponent == "c.jpg")
    }

    @Test func picksAPlayableBitrateAndSkipsUnavailablePosts() throws {
        let variants = [10_000_000, 2_000_000, 500_000].map { ["content_type": "video/mp4", "bitrate": $0, "url": "https://v.dev/\($0)"] as [String: Any] }
        let video: [String: Any] = ["type": "video", "url": "u", "media_url_https": "https://p.dev", "video_info": ["variants": variants, "duration_millis": 1500]]
        let bookmark = try #require(Bookmark(post: json(post("1", ["extended_entities": ["media": [video]]]))))
        #expect(bookmark.media.first?.videoURL?.absoluteString == "https://v.dev/2000000")
        #expect(bookmark.media.first?.durationMs == 1500)
        #expect(Bookmark(post: json(["__typename": "TweetTombstone"])) == nil)
    }
}

struct LoginTests {
    private let library = temporaryDirectory()

    private func find(chromePassword: String? = "peanuts") throws -> XLogin {
        try BrowserLogins(library: library, chromePassword: { chromePassword }).find()
    }

    private func store(_ path: String) throws -> URL {
        let file = library.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return file
    }

    /// Encrypted with OpenSSL the way Chrome does it, using the password "peanuts".
    private static let current = (token: "763130e90e999aff5aec3a49e121d2d9a164bbe042c1aa3fbc49372056485767de539d7a2ac2ac56ed2362fef1dc909647e570",
                                  csrf: "763130e90e999aff5aec3a49e121d2d9a164bbe042c1aa3fbc49372056485767de539db04c8574135e3d1dd3d71a540d3eba3d")
    private static let beforeHostHashes = (token: "7631301ec29d393ecafadba2717052bc4339c2", csrf: "763130206457d806ee90f087c3cba9042baf58")

    @discardableResult
    private func addChrome(version: Int = 24, _ values: (token: String, csrf: String) = current) throws -> Database {
        let database = try Database(url: store("Application Support/Google/Chrome/Default/Cookies"))
        try database.script("""
            CREATE TABLE meta (key TEXT, value TEXT); INSERT INTO meta VALUES ('version', '\(version)');
            CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT, encrypted_value BLOB);
            INSERT INTO cookies VALUES ('.x.com', 'auth_token', '', x'\(values.token)'), ('.x.com', 'ct0', '', x'\(values.csrf)');
            """)
        return database
    }

    private func addFirefox(_ cookies: String = "('.x.com', 'auth_token', 'fox-token'), ('.x.com', 'ct0', 'fox-csrf')") throws {
        try Database(url: store("Application Support/Firefox/Profiles/a.default-release/cookies.sqlite"))
            .script("CREATE TABLE moz_cookies (host TEXT, name TEXT, value TEXT); INSERT INTO moz_cookies VALUES \(cookies);")
    }

    /// Written by macOS itself, with made-up values.
    private static let safariFile = Data(base64Encoded: """
        Y29vawAAAAIAAAFCAAAApwAAAQACAAAAFAAAAK8AAAAAAAAAmwAAAAAAAAARQgAAAAAAADgAAAA/AAAASgAAAEwAAAAAAAAAAAAAAAAAABTZeslBAAAAFC1zyEEueC5jb20A\
        YXV0aF90b2tlbgAvAHNhZmFyaS10b2tlbgBicGxpc3QwMNEBAlpBY2Nlc3NUaW1lI0HIcy0UGe/YCAsWAAAAAAAAAQEAAAAAAAAAAwAAAAAAAAAAAAAAAAAAAB+TAAAAAAAA\
        ABFCAAAAAAAAOAAAAD8AAABDAAAARQAAAAAAAAAAAAAAAAAAFNl6yUEAAAAULXPIQS54LmNvbQBjdDAALwBzYWZhcmktY3NyZgBicGxpc3QwMNEBAlpBY2Nlc3NUaW1lI0HI\
        cy0UHcJdCAsWAAAAAAAAAQEAAAAAAAAAAwAAAAAAAAAAAAAAAAAAAB8AAAEAAQAAABAAAAAAAAAAlwAAAAAAAAARQgAAAAAAADgAAABFAAAASQAAAEsAAAAAAAAAAAAAAAAA\
        ABTZeslBAAAAFC1zyEEuZXhhbXBsZS5jb20AY3QwAC8AZWxzZXdoZXJlAGJwbGlzdDAw0QECWkFjY2Vzc1RpbWUjQchzLRQdyCEICxYAAAAAAAABAQAAAAAAAAADAAAAAAAA\
        AAAAAAAAAAAAHwAAFskHFyAFAAAAS2JwbGlzdDAw0QECXxAYTlNIVFRQQ29va2llQWNjZXB0UG9saWN5EAIICyYAAAAAAAABAQAAAAAAAAADAAAAAAAAAAAAAAAAAAAAKA==
        """)!

    @Test func readsChromeWhileItsLatestChangesAreStillInTheLog() throws {
        let running = try addChrome()
        let login = try find()
        withExtendedLifetime(running) {}
        #expect(login == XLogin(authToken: "chrome-token", csrfToken: "chrome-csrf"))
    }

    @Test func readsOlderChromeCookies() throws {
        try addChrome(version: 23, Self.beforeHostHashes)
        #expect(try find() == XLogin(authToken: "chrome-token", csrfToken: "chrome-csrf"))
    }

    @Test func fallsBackToFirefoxWhenChromeStaysLocked() throws {
        try addChrome()
        #expect(throws: SyncProblem.keychainDenied) { try find(chromePassword: nil) }
        try addFirefox()
        #expect(try find(chromePassword: nil) == XLogin(authToken: "fox-token", csrfToken: "fox-csrf"))
    }

    @Test func neverMixesCookiesFromTwoSites() throws {
        try addFirefox("('.x.com', 'auth_token', 'new'), ('.twitter.com', 'auth_token', 'old'), ('.twitter.com', 'ct0', 'old-csrf')")
        #expect(try find() == XLogin(authToken: "old", csrfToken: "old-csrf"))
    }

    @Test func readsSafari() throws {
        try Self.safariFile.write(to: store("Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"))
        #expect(try find() == XLogin(authToken: "safari-token", csrfToken: "safari-csrf"))
    }

    @Test func damagedSafariFilesAreHarmless() {
        for length in 0..<Self.safariFile.count {
            _ = SafariCookies.decode(Self.safariFile.prefix(length))
            var damaged = Self.safariFile
            damaged[length] = 0xFF
            _ = SafariCookies.decode(damaged)
        }
        #expect(SafariCookies.decode(Self.safariFile).count == 3)
    }

    @Test(arguments: ["Application Support/Google/Chrome/Default/Cookies", "Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"])
    func saysWhenMacOSDeniesAccess(path: String) throws {
        let file = try store(path)
        try Data("locked".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(throws: SyncProblem.accessDenied) { try find() }
        let closed = try #require(ProtectedFolder.firstClosed(chromeProfile: nil, library: library))
        #expect(closed.loginFile == file)
        #expect(closed.url.path == file.deletingLastPathComponent().path)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(ProtectedFolder.firstClosed(chromeProfile: nil, library: library) == nil)
    }

    @Test func saysWhenNoBrowserIsSignedIn() {
        #expect(throws: SyncProblem.noLogin) { try find() }
    }
}

private final class FakeX: @unchecked Sendable {
    typealias Answer = (code: Int, body: String)
    private let lock = NSLock()
    private var received: [URLRequest] = []
    private let answer: @Sendable (URLRequest, Int) throws -> Answer

    init(_ answer: @escaping @Sendable (_ request: URLRequest, _ index: Int) throws -> Answer) { self.answer = answer }

    var requests: [URLRequest] { lock.withLock { received } }

    @Sendable func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let index = lock.withLock {
            received.append(request)
            return received.count - 1
        }
        let (code, body) = try answer(request, index)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }

    static func timeline(_ ids: [String], next: String?) -> Answer {
        let posts = ids.map { #"{"content":{"itemContent":{"tweet_results":{"result":{"rest_id":"\#($0)","core":{"user_results":{"result":{"core":{"screen_name":"ada"}}}}}}}}}"# }
        let cursor = next.map { [#"{"content":{"cursorType":"Bottom","value":"\#($0)"}}"#] } ?? []
        return (200, #"{"data":{"bookmark_timeline_v2":{"timeline":{"instructions":[{"entries":[\#((posts + cursor).joined(separator: ","))]}]}}}}"#)
    }
}

struct FetchTests {
    private let directory: URL

    init() throws {
        directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func source(_ x: FakeX, readLogin: @escaping @Sendable () throws -> XLogin = { XLogin(authToken: "token", csrfToken: "csrf") }) -> XSource {
        let source = XSource(dataDirectory: directory, fetch: x.fetch, readLogin: readLogin)
        source.pageDelay = .zero
        source.retryDelay = .zero
        return source
    }

    private func ids(_ source: XSource, from cursor: String? = nil) async throws -> [[String]] {
        var pages: [[String]] = []
        for try await page in source.pages(from: cursor) { pages.append(page.bookmarks.map(\.id)) }
        return pages
    }

    private func query(_ request: URLRequest, _ name: String) throws -> JSON {
        let items = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems)
        return try JSON(data: Data(#require(items.first { $0.name == name }?.value).utf8))
    }

    @Test func followsCursorsToTheEnd() async throws {
        let x = FakeX { _, index in [FakeX.timeline(["3", "2"], next: "a+b/c=="), FakeX.timeline(["1"], next: "last"), FakeX.timeline([], next: "more")][index] }
        #expect(try await ids(source(x)) == [["3", "2"], ["1"], []])
        let cursors = try x.requests.map { try query($0, "variables")["cursor"].string }
        #expect(cursors == [nil, "a+b/c==", "last"])
        #expect(x.requests[1].url!.absoluteString.contains("a%2Bb%2Fc%3D%3D"))
        #expect(x.requests[0].value(forHTTPHeaderField: "cookie") == "auth_token=token; ct0=csrf")
        #expect(x.requests[0].value(forHTTPHeaderField: "x-csrf-token") == "csrf")
        let features = try query(x.requests[0], "features")
        #expect(features["graphql_timeline_v2_bookmark_timeline"].number == 1)
    }

    @Test func includesPostsWithRestrictions() async throws {
        let wrapped = FakeX.timeline(["1"], next: nil).body.replacingOccurrences(of: #""result":{"rest_id""#, with: #""result":{"__typename":"TweetWithVisibilityResults","tweet":{"rest_id""#)
            .replacingOccurrences(of: #""ada"}}}}"#, with: #""ada"}}}}}"#)
        #expect(try await ids(source(FakeX { _, _ in (200, wrapped) })) == [["1"]])
    }

    @Test func continuesFromASavedCursorAndStopsWhenItRepeats() async throws {
        let x = FakeX { _, _ in FakeX.timeline(["1"], next: "same") }
        #expect(try await ids(source(x), from: "same") == [["1"]])
    }

    @Test func looksUpARenamedQueryOnXProAndRemembersIt() async throws {
        let answer: @Sendable (URLRequest, Int) -> FakeX.Answer = { request, _ in
            let url = request.url!.absoluteString
            if url == "https://pro.x.com/" {
                return (200, #"<script src="https://abs.twimg.com/gryphon-client/client-web/main.1.js"></script><script src="https://abs.twimg.com/gryphon-client/client-web/b.2.js">"#)
            }
            if url.hasSuffix("b.2.js") { return (200, #"{queryId:"wrong",operationName:"BookmarkFolders"},{queryId:"new-ID_1",operationName:"Bookmarks",x:1}"#) }
            return url.contains("/new-ID_1/Bookmarks") ? FakeX.timeline(["1"], next: nil) : (404, "")
        }
        let first = FakeX(answer)
        #expect(try await ids(source(first)) == [["1"]])
        let scripts = first.requests.filter { $0.url!.host() == "abs.twimg.com" }
        #expect(!scripts.isEmpty)
        #expect(scripts.allSatisfy { $0.value(forHTTPHeaderField: "cookie") == nil })

        let second = FakeX(answer)
        #expect(try await ids(source(second)) == [["1"]])
        #expect(second.requests.count == 1)
    }

    @Test func keepsUsingTheQueryThatWorked() async throws {
        let x = FakeX { request, index in
            request.url!.absoluteString.contains(XQuery.builtInIDs[0]) ? (404, "") : FakeX.timeline(["\(index)"], next: index < 3 ? "c\(index)" : nil)
        }
        #expect(try await ids(source(x)) == [["1"], ["2"], ["3"]])
    }

    @Test func retriesAHiccup() async throws {
        let x = FakeX { _, index in index < 2 ? (503, "") : FakeX.timeline(["1"], next: nil) }
        #expect(try await ids(source(x)) == [["1"]])
    }

    @Test(arguments: [
        (401, "", SyncProblem.signedOut), (403, "", .signedOut), (429, "", .rateLimited), (404, "", .queryChanged),
        (500, "", .failed("X answered with error 500.")), (200, #"{"errors":[{"message":"Dependency down"}]}"#, .failed("Dependency down")),
        (200, "<html>", .failed("X sent an answer Roost doesn’t understand.")),
    ])
    func explainsWhatXRefused(code: Int, body: String, problem: SyncProblem) async throws {
        let x = FakeX { _, _ in (code, body) }
        await #expect(throws: problem) { try await ids(source(x)) }
    }

    @Test func explainsConnectionTrouble() async throws {
        await #expect(throws: SyncProblem.fetchStalled) { try await ids(source(FakeX { _, _ in throw URLError(.timedOut) })) }
        let offline = URLError(.notConnectedToInternet)
        await #expect(throws: SyncProblem.failed(offline.localizedDescription)) { try await ids(source(FakeX { _, _ in throw offline })) }
    }

    @Test func givesUpOnAStuckLoginAndJoinsItNextTime() async throws {
        let macOS = DispatchSemaphore(value: 0)
        let reads = Counter()
        let x = FakeX { _, _ in FakeX.timeline(["1"], next: nil) }
        let source = source(x) {
            reads.increment()
            macOS.wait()
            return XLogin(authToken: "token", csrfToken: "csrf")
        }
        source.loginLimit = .milliseconds(100)
        await #expect(throws: SyncProblem.loginStalled) { try await ids(source) }

        source.loginLimit = .seconds(20)
        let retry = Task { try await ids(source) }
        try await Task.sleep(for: .milliseconds(100))
        macOS.signal()
        #expect(try await retry.value == [["1"]])
        #expect(reads.count == 1)
    }

    @Test func cancellingDoesNotWaitForAStuckLogin() async throws {
        let macOS = DispatchSemaphore(value: 0)
        defer { macOS.signal() }
        let source = source(FakeX { _, _ in (500, "") }) {
            macOS.wait()
            throw SyncProblem.noLogin
        }
        let sync = Task { try await ids(source) }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        sync.cancel()
        _ = await sync.result
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    @Test func theLoginIsOnlySentToX() {
        #expect(["https://x.com/login", "https://pro.x.com/"].allSatisfy { LoginStaysOnX.allows(URL(string: $0)) })
        #expect(!["https://evilx.com/", "https://x.com.evil.dev/", "http://x.com/", "https://abs.twimg.com/"].contains { LoginStaysOnX.allows(URL(string: $0)) })
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}
