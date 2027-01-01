import CommonCrypto
import Foundation

/// The two cookies that make up a signed-in session on X.
public struct XLogin: Equatable, Sendable {
    public var authToken: String
    public var csrfToken: String

    /// Pairs cookies from the same site, preferring x.com over the old twitter.com.
    init?(_ cookies: [BrowserCookie]) {
        let pairs = ["x.com", "twitter.com"].lazy.compactMap { site -> (String, String)? in
            func value(_ name: String) -> String? {
                cookies.first { $0.name == name && $0.site == site && !$0.value.isEmpty }?.value
            }
            guard let authToken = value("auth_token"), let csrfToken = value("ct0") else { return nil }
            return (authToken, csrfToken)
        }
        guard let (authToken, csrfToken) = pairs.first else { return nil }
        self.init(authToken: authToken, csrfToken: csrfToken)
    }

    init(authToken: String, csrfToken: String) {
        self.authToken = authToken
        self.csrfToken = csrfToken
    }
}

struct BrowserCookie: Equatable {
    var host: String
    var name: String
    var value: String

    var site: String { host.hasPrefix(".") ? String(host.dropFirst()) : host }
}

/// A browser folder that macOS keeps Roost out of.
public struct ProtectedFolder: Equatable, Sendable {
    public let browser: String
    public let url: URL
    public let loginFile: URL

    public init(browser: String, url: URL, loginFile: URL) {
        self.browser = browser
        self.url = url
        self.loginFile = loginFile
    }

    /// The first one in the order logins are looked for, or nil when none is closed.
    public static func firstClosed(chromeProfile: String?, library: URL = .libraryDirectory) -> ProtectedFolder? {
        let safari = library.appending(path: "Containers/com.apple.Safari/Data/Library/Cookies")
        let chrome = BrowserLogins.chromeFolder(in: library, profile: chromeProfile)
        return [
            ProtectedFolder(browser: "Chrome", url: chrome, loginFile: chrome.appending(path: "Cookies")),
            ProtectedFolder(browser: "Chrome", url: chrome, loginFile: chrome.appending(path: "Network/Cookies")),
            ProtectedFolder(browser: "Safari", url: safari, loginFile: safari.appending(path: "Cookies.binarycookies")),
        ].first(where: \.isClosed)
    }

    public var isClosed: Bool {
        let descriptor = open(loginFile.path, O_RDONLY)
        guard descriptor < 0 else {
            close(descriptor)
            return false
        }
        return errno == EPERM || errno == EACCES
    }
}

/// Finds the X login in whichever browser has one.
struct BrowserLogins {
    var library = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
    var chromeProfile: String?
    var chromePassword: () -> String?

    private static let filter = "IN ('.x.com', 'x.com', '.twitter.com', 'twitter.com') AND name IN ('auth_token', 'ct0')"

    func find() throws -> XLogin {
        var problem: Error?
        for read in [chrome, firefox, safari] {
            do {
                if let login = XLogin(try read()) { return login }
            } catch {
                problem = problem ?? error
            }
        }
        let denials = [CocoaError.fileReadNoPermission, .fileWriteNoPermission]
        if let error = problem as? CocoaError, denials.contains(error.code) { throw SyncProblem.accessDenied }
        throw problem ?? SyncProblem.noLogin
    }

    // MARK: Chrome

    private func chrome() throws -> [BrowserCookie] {
        let profile = Self.chromeFolder(in: library, profile: chromeProfile)
        for file in [profile.appending(path: "Cookies"), profile.appending(path: "Network/Cookies")] {
            if let stored = try Self.withCopy(of: file, Self.storedCookies) { return try decrypted(stored) }
        }
        return []
    }

    static func chromeFolder(in library: URL, profile: String?) -> URL {
        library.appending(path: "Application Support/Google/Chrome/\(profile ?? "Default")")
    }

    private typealias StoredCookie = (cookie: BrowserCookie, encrypted: Data, hasHostHash: Bool)

    private static func storedCookies(in database: Database) throws -> [StoredCookie] {
        let version = try database.rows("SELECT value FROM meta WHERE key = 'version'") { $0.int(0) }.first ?? 0
        return try database.rows("SELECT host_key, name, value, encrypted_value FROM cookies WHERE host_key \(filter)") {
            (BrowserCookie(host: $0.text(0), name: $0.text(1), value: $0.text(2)), $0.data(3), version >= 24)
        }
    }

    private func decrypted(_ stored: [StoredCookie]) throws -> [BrowserCookie] {
        guard stored.contains(where: \.cookie.value.isEmpty) else { return stored.map(\.cookie) }
        guard let cipher = chromePassword().flatMap(ChromeCipher.init) else { throw SyncProblem.keychainDenied }
        return stored.map { cookie, encrypted, hasHostHash in
            guard cookie.value.isEmpty else { return cookie }
            return BrowserCookie(host: cookie.host, name: cookie.name, value: cipher.decrypt(encrypted, hasHostHash: hasHostHash) ?? "")
        }
    }

    // MARK: Firefox

    private func firefox() throws -> [BrowserCookie] {
        let profiles = library.appending(path: "Application Support/Firefox/Profiles")
        guard let names = try Self.ifPresent({ try FileManager.default.contentsOfDirectory(atPath: profiles.path) }) else { return [] }
        let likeliestFirst = names.sorted { $0.contains("default-release") && !$1.contains("default-release") }
        for name in likeliestFirst {
            let cookies = try Self.withCopy(of: profiles.appending(path: "\(name)/cookies.sqlite")) { database in
                try database.rows("SELECT host, name, value FROM moz_cookies WHERE host \(Self.filter)") {
                    BrowserCookie(host: $0.text(0), name: $0.text(1), value: $0.text(2))
                }
            }
            if let cookies, XLogin(cookies) != nil { return cookies }
        }
        return []
    }

    // MARK: Safari

    private func safari() throws -> [BrowserCookie] {
        for folder in ["Containers/com.apple.Safari/Data/Library/Cookies", "Cookies"] {
            let file = library.appending(path: "\(folder)/Cookies.binarycookies")
            if let data = try Self.ifPresent({ try Data(contentsOf: file) }) { return SafariCookies.decode(data) }
        }
        return []
    }

    // MARK: Files

    private static func ifPresent<T>(_ read: () throws -> T) throws -> T? {
        do {
            return try read()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    /// Browsers keep their database locked and recent changes in a `-wal` file, so read a private copy of both.
    private static func withCopy<T>(of file: URL, _ read: (Database) throws -> T) throws -> T? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "roost-login-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appending(path: "cookies")
        guard try ifPresent({ try FileManager.default.copyItem(at: file, to: copy) }) != nil else { return nil }
        _ = try ifPresent { try FileManager.default.copyItem(atPath: file.path + "-wal", toPath: copy.path + "-wal") }
        return try read(Database(url: copy))
    }
}

/// Asks through Apple's `security` tool, so an earlier "Always Allow" outlives updates to Roost.
final class ChromePassword: @unchecked Sendable {
    private let lock = NSLock()
    private var request: Process?

    func read() -> String? {
        let security = Process()
        security.executableURL = URL(filePath: "/usr/bin/security")
        security.arguments = ["find-generic-password", "-w", "-a", "Chrome", "-s", "Chrome Safe Storage"]
        let output = Pipe()
        security.standardOutput = output
        security.standardError = FileHandle.nullDevice
        do {
            try lock.withLock {
                try security.run()
                request = security
            }
        } catch { return nil }
        let password = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        security.waitUntilExit()
        return security.terminationStatus == 0 ? password.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Takes an unanswered keychain prompt off the screen.
    func cancel() {
        lock.withLock {
            if let request, request.isRunning { request.terminate() }
        }
    }
}

/// Chrome encrypts cookies with AES-128-CBC, using a key derived from a password in the keychain.
struct ChromeCipher {
    private let key: [UInt8]
    private static let vector = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)

    init?(password: String) {
        guard !password.isEmpty else { return nil }
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let result = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        guard result == kCCSuccess else { return nil }
        self.key = key
    }

    func decrypt(_ value: Data, hasHostHash: Bool) -> String? {
        guard value.starts(with: Data("v10".utf8)), let plain = crypt(CCOperation(kCCDecrypt), value.dropFirst(3)) else { return nil }
        return String(data: hasHostHash ? plain.dropFirst(32) : plain, encoding: .utf8)
    }

    func crypt(_ operation: CCOperation, _ input: Data) -> Data? {
        let input = [UInt8](input)
        var output = [UInt8](repeating: 0, count: input.count + kCCBlockSizeAES128)
        var count = 0
        let result = CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key, key.count, Self.vector,
                             input, input.count, &output, output.count, &count)
        return result == kCCSuccess ? Data(output.prefix(count)) : nil
    }
}

/// Reads `Cookies.binarycookies`: a big-endian list of pages, each holding little-endian cookie records.
enum SafariCookies {
    static func decode(_ data: Data) -> [BrowserCookie] {
        let file = Bytes(data)
        guard data.starts(with: Data("cook".utf8)), let pageCount = file.int(4, bigEndian: true) else { return [] }
        var cookies: [BrowserCookie] = []
        var start = 8 + pageCount * 4
        for index in 0..<min(pageCount, data.count / 4) {
            guard let size = file.int(8 + index * 4, bigEndian: true), let page = file.slice(start, size) else { break }
            cookies += decodePage(page)
            start += size
        }
        return cookies
    }

    private static func decodePage(_ page: Bytes) -> [BrowserCookie] {
        let count = min(page.int(4) ?? 0, page.count / 4)
        return (0..<count).compactMap { index in
            guard let offset = page.int(8 + index * 4), let size = page.int(offset), let cookie = page.slice(offset, size),
                  let host = cookie.int(16).flatMap(cookie.string), let name = cookie.int(20).flatMap(cookie.string),
                  let value = cookie.int(28).flatMap(cookie.string) else { return nil }
            return BrowserCookie(host: host, name: name, value: value)
        }
    }

    private struct Bytes {
        private let bytes: [UInt8]
        var count: Int { bytes.count }

        init(_ data: some Sequence<UInt8>) { bytes = Array(data) }

        func int(_ offset: Int, bigEndian: Bool = false) -> Int? {
            guard offset >= 0, offset + 4 <= count else { return nil }
            let word = bytes[offset..<offset + 4]
            return (bigEndian ? Array(word) : word.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }

        func slice(_ offset: Int, _ length: Int) -> Bytes? {
            guard offset >= 0, length >= 0, offset + length <= count else { return nil }
            return Bytes(bytes[offset..<offset + length])
        }

        func string(_ offset: Int) -> String? {
            guard offset > 0, offset < count, let end = bytes[offset...].firstIndex(of: 0) else { return nil }
            return String(bytes: bytes[offset..<end], encoding: .utf8)
        }
    }
}
