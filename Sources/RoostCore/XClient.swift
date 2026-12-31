import Foundation

typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

/// Fetches bookmarks the way x.com does, as whoever is signed in to X in the browser.
public final class XSource: BookmarkSource, @unchecked Sendable {
    private let logins: LoginReader
    private let fetch: Fetch
    private let queryIDFile: URL
    private let stopAsking: @Sendable () -> Void
    var loginLimit = Duration.seconds(60)
    var pageDelay = Duration.milliseconds(350)
    var retryDelay = Duration.milliseconds(500)

    public convenience init(dataDirectory: URL, chromeProfile: @escaping @Sendable () -> String?) {
        let password = ChromePassword()
        self.init(dataDirectory: dataDirectory, fetch: WebSession.fetch, stopAsking: { password.cancel() }) {
            try BrowserLogins(chromeProfile: chromeProfile(), chromePassword: password.read).find()
        }
    }

    init(dataDirectory: URL, fetch: @escaping Fetch, stopAsking: @escaping @Sendable () -> Void = {}, readLogin: @escaping @Sendable () throws -> XLogin) {
        logins = LoginReader(readLogin)
        self.fetch = fetch
        self.stopAsking = stopAsking
        queryIDFile = dataDirectory.appending(path: "bookmarks-query-id")
    }

    public func pages(from start: String?) -> AsyncThrowingStream<BookmarkPage, Error> {
        AsyncThrowingStream { continuation in
            let reader = Task.detached { [self] in
                do {
                    let login = try await logins.login(within: loginLimit)
                    var client = XClient(login: login, fetch: fetch, queryIDFile: queryIDFile, retryDelay: retryDelay)
                    var cursor = start
                    repeat {
                        let page = try await client.page(after: cursor)
                        continuation.yield(page)
                        cursor = page.nextCursor
                        if cursor != nil { try await Task.sleep(for: pageDelay) }
                    } while cursor != nil
                    continuation.finish()
                } catch let error as URLError where error.code == .timedOut {
                    continuation.finish(throwing: SyncProblem.fetchStalled)
                } catch let error as URLError where error.code != .cancelled {
                    continuation.finish(throwing: SyncProblem.failed(error.localizedDescription))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { [stopAsking] _ in
                reader.cancel()
                stopAsking()
            }
        }
    }
}

/// macOS can leave a file request unanswered, and a thread waiting for one can't be interrupted.
/// Each read therefore gets its own thread, and a sync started while one is stuck joins it instead of adding another.
final class LoginReader: @unchecked Sendable {
    private typealias Waiter = AsyncThrowingStream<XLogin, Error>.Continuation
    private let lock = NSLock()
    private let read: @Sendable () throws -> XLogin
    private var waiters: [Waiter] = []

    init(_ read: @escaping @Sendable () throws -> XLogin) { self.read = read }

    func login(within limit: Duration) async throws -> XLogin {
        let (logins, waiter) = AsyncThrowingStream<XLogin, Error>.makeStream()
        join(waiter)
        let deadline = Task {
            try await Task.sleep(for: limit)
            waiter.finish(throwing: SyncProblem.loginStalled)
        }
        defer { deadline.cancel() }
        for try await login in logins { return login }
        throw CancellationError()
    }

    private func join(_ waiter: Waiter) {
        lock.withLock {
            waiters.append(waiter)
            guard waiters.count == 1 else { return }
            Thread.detachNewThread { [self] in
                let login = Result { try read() }
                let waiting = lock.withLock {
                    defer { waiters = [] }
                    return waiters
                }
                waiting.forEach { $0.yield(with: login) }
            }
        }
    }
}

struct XClient {
    let login: XLogin
    let fetch: Fetch
    let queryIDFile: URL
    let retryDelay: Duration
    private var queryIDs: [String]
    private let clientID = UUID().uuidString.lowercased()
    private let deviceID = UUID().uuidString.lowercased()

    /// Public: x.com sends the same token for every visitor.
    private static let webToken = "AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    init(login: XLogin, fetch: @escaping Fetch, queryIDFile: URL, retryDelay: Duration) {
        self.login = login
        self.fetch = fetch
        self.queryIDFile = queryIDFile
        self.retryDelay = retryDelay
        let found = try? String(contentsOf: queryIDFile, encoding: .utf8)
        queryIDs = [found].compactMap { $0 } + XQuery.builtInIDs
    }

    /// X renames its queries now and then, and answers 404 to the old names.
    mutating func page(after cursor: String?) async throws -> BookmarkPage {
        for id in queryIDs {
            guard let page = try await page(after: cursor, queryID: id) else { continue }
            queryIDs = [id]
            return page
        }
        guard let id = try await currentQueryID(), let page = try await page(after: cursor, queryID: id) else { throw SyncProblem.queryChanged }
        queryIDs = [id]
        try? id.write(to: queryIDFile, atomically: true, encoding: .utf8)
        return page
    }

    private func page(after cursor: String?, queryID: String) async throws -> BookmarkPage? {
        let (data, response) = try await answer(to: bookmarksRequest(after: cursor, queryID: queryID))
        switch response.statusCode {
        case 200:
            let answer = (try? JSON(data: data)) ?? JSON(nil)
            if let page = BookmarkPage(answer, after: cursor) { return page }
            throw SyncProblem.failed(answer["errors"].array.first?["message"].string ?? "X sent an answer Roost doesn’t understand.")
        case 404: return nil
        case 401, 403: throw SyncProblem.signedOut
        case 429: throw SyncProblem.rateLimited
        default: throw SyncProblem.failed("X answered with error \(response.statusCode).")
        }
    }

    private func answer(to request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        for delay in [retryDelay, retryDelay * 2] {
            let (data, response) = try await fetch(request)
            let requestedDelay = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            let isWorthRetrying = [429, 500, 502, 503, 504].contains(response.statusCode) && requestedDelay ?? 0 <= 10
            guard isWorthRetrying else { return (data, response) }
            try await Task.sleep(for: requestedDelay.map { .seconds(max($0, 0)) } ?? delay)
        }
        return try await fetch(request)
    }

    private func bookmarksRequest(after cursor: String?, queryID: String) -> URLRequest {
        var request = pageRequest(XQuery.url(id: queryID, cursor: cursor), signedIn: true)
        let transactionID = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0 ... .max)) }.joined()
        let headers = [
            "authorization": "Bearer " + Self.webToken, "x-csrf-token": login.csrfToken, "x-twitter-auth-type": "OAuth2Session",
            "x-twitter-active-user": "yes", "x-twitter-client-language": "en", "x-client-uuid": clientID,
            "x-twitter-client-deviceid": deviceID, "x-client-transaction-id": transactionID,
            "origin": "https://x.com", "referer": "https://x.com/", "content-type": "application/json",
        ]
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        return request
    }

    private func pageRequest(_ url: URL, signedIn: Bool) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("*/*", forHTTPHeaderField: "accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "accept-language")
        request.setValue(Self.userAgent, forHTTPHeaderField: "user-agent")
        if signedIn { request.setValue("auth_token=\(login.authToken); ct0=\(login.csrfToken)", forHTTPHeaderField: "cookie") }
        return request
    }

    // MARK: Finding the current query

    /// x.com has moved to a client with other queries, but X Pro still uses this one and names it in its scripts.
    private func currentQueryID() async throws -> String? {
        let page = try await text(at: URL(string: "https://pro.x.com/")!, signedIn: true)
        let scripts = Set(page.matches(of: #"https://abs\.twimg\.com/gryphon-client/client-web/[A-Za-z0-9./-]+\.js"#)).compactMap(URL.init)
        return try await withThrowingTaskGroup(of: String?.self) { group in
            var remaining = scripts.makeIterator()
            func scanNext() {
                guard let script = remaining.next() else { return }
                group.addTask {
                    let code = try? await text(at: script, signedIn: false)
                    return code?.matches(of: #"(?<=queryId:\s{0,4}["'])[\w-]+(?=["'],\s{0,4}operationName:\s{0,4}["']Bookmarks["'])"#).first
                }
            }
            for _ in 0..<6 { scanNext() }
            while let found = try await group.next() {
                if let found {
                    group.cancelAll()
                    return found
                }
                scanNext()
            }
            try Task.checkCancellation()
            return nil
        }
    }

    private func text(at url: URL, signedIn: Bool) async throws -> String {
        let (data, response) = try await fetch(pageRequest(url, signedIn: signedIn))
        return response.statusCode == 200 ? String(decoding: data, as: UTF8.self) : ""
    }
}

enum WebSession {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration, delegate: LoginStaysOnX(), delegateQueue: nil)
    }()

    static let fetch: Fetch = { request in
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

/// Requests carry the login, so a redirect to another site isn't followed.
final class LoginStaysOnX: NSObject, URLSessionTaskDelegate {
    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host() else { return false }
        return host == "x.com" || host.hasSuffix(".x.com")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        Self.allows(request.url) ? request : nil
    }
}

private extension String {
    func matches(of pattern: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: pattern)
        return expression.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap { Range($0.range, in: self).map { String(self[$0]) } }
    }
}
