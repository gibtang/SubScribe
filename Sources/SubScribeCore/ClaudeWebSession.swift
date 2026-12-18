import Foundation
import Security

/// Opt-in browser fallback for Claude: read the claude.ai sign-in a browser or
/// the Claude desktop app already holds, and query the same usage figures the
/// claude.ai settings page shows. Off by default; the UI explains exactly what
/// enabling it requires before it is turned on.
public enum BrowserFallback {
    private static let key = "subscribe.browserFallback"

    public static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// A claude.ai web sign-in found on this Mac: the Claude desktop app's cookie
/// jar, a Chromium browser's (sealed with its "<Name> Safe Storage" keychain
/// item), or Firefox's (plaintext). Cookies live in memory for one request;
/// nothing is written anywhere and only claude.ai is contacted.
public enum ClaudeWebSession {
    static let origin = "https://claude.ai"
    /// Cloudflare wants a browser-looking agent next to any cf_clearance.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Claude/1.0 Chrome/130 Safari/537.36"
    static let wanted = ["sessionKey", "lastActiveOrg", "cf_clearance", "__ssid", "anthropic-device-id", "routingHint"]

    enum Jar {
        case chromium(path: String, service: String)
        case firefox(path: String)
    }

    struct Source {
        let name: String
        let jar: Jar
    }

    static var support: String { NSHomeDirectory() + "/Library/Application Support" }

    /// Chromium browsers (folder under Application Support, Safe Storage item).
    static let chromiumBrowsers: [(name: String, folder: String, service: String)] = [
        ("Claude app", "Claude", "Claude Safe Storage"),
        ("Chrome", "Google/Chrome", "Chrome Safe Storage"),
        ("Edge", "Microsoft Edge", "Microsoft Edge Safe Storage"),
        ("Brave", "BraveSoftware/Brave-Browser", "Brave Safe Storage"),
        ("Arc", "Arc/User Data", "Arc Safe Storage"),
        ("Vivaldi", "Vivaldi", "Vivaldi Safe Storage"),
        ("Chromium", "Chromium", "Chromium Safe Storage"),
    ]

    /// Jars whose files exist (no cookie values read).
    public static func detectedNames() -> [String] {
        var names: [String] = []
        for browser in chromiumBrowsers {
            if hasChromiumCookies(support + "/" + browser.folder) { names.append(browser.name) }
        }
        let firefox = support + "/Firefox"
        if let profiles = try? FileManager.default.contentsOfDirectory(atPath: firefox) {
            for profile in profiles where FileManager.default.fileExists(atPath: "\(firefox)/\(profile)/cookies.sqlite") {
                names.append("Firefox")
                break
            }
        }
        return names
    }

    private static func hasChromiumCookies(_ base: String) -> Bool {
        // Default profile plus any numbered/named ones.
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: base) else { return false }
        if FileManager.default.fileExists(atPath: base + "/Default/Cookies") { return true }
        for entry in entries {
            if FileManager.default.fileExists(atPath: base + "/" + entry + "/Cookies") { return true }
        }
        return false
    }

    static func sources() -> [Source] {
        var out: [Source] = []
        for browser in chromiumBrowsers {
            let base = support + "/" + browser.folder
            let candidates: [(String, String)] = [
                ("Default", base + "/Default/Cookies"),
            ] + ((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? [])
                .filter { $0 != "Default" && !$0.hasPrefix(".") }
                .map { ($0, base + "/" + $0 + "/Cookies") }
            for (profile, path) in candidates where FileManager.default.fileExists(atPath: path) {
                out.append(Source(name: profile == "Default" ? browser.name : "\(browser.name) (\(profile))", jar: .chromium(path: path, service: browser.service)))
            }
        }
        let firefox = support + "/Firefox"
        if let profiles = try? FileManager.default.contentsOfDirectory(atPath: firefox) {
            for profile in profiles where FileManager.default.fileExists(atPath: "\(firefox)/\(profile)/cookies.sqlite") {
                out.append(Source(name: "Firefox (\(profile))", jar: .firefox(path: "\(firefox)/\(profile)/cookies.sqlite")))
            }
        }
        return out
    }

    // MARK: - Cookie reading

    /// Copies the database (and its -wal) to a private temp dir so the browser
    /// keeps running untouched, then reads from the copy.
    static func withCopy<T>(of path: String, _ body: (String) -> [T]) -> [T] {
        let fm = FileManager.default
        guard fm.isReadableFile(atPath: path) else { return [] }
        let dir = fm.temporaryDirectory.appendingPathComponent("subscribe-cookies-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil else {
            return []
        }
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("cookies.db").path
        guard (try? fm.copyItem(atPath: path, toPath: copy)) != nil else { return [] }
        for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: path + suffix) {
            try? fm.copyItem(atPath: path + suffix, toPath: copy + suffix)
        }
        return body(copy)
    }

    enum Lookup {
        case session([String: String])
        case refused
        case missing
    }

    static func read(_ source: Source, interactive: Bool) -> Lookup {
        let names = wanted.map { "'\($0)'" }.joined(separator: ",")
        var cookies: [String: String] = [:]
        switch source.jar {
        case .firefox(let path):
            let rows = withCopy(of: path) {
                SQLite.rows(inFile: $0, query: "select name, value from moz_cookies where (host = 'claude.ai' or host like '%.claude.ai') and name in (\(names))")
            }
            for row in rows {
                if let name = row[0], let value = row[1] { cookies[name] = value }
            }
        case .chromium(let path, let service):
            let rows = withCopy(of: path) {
                SQLite.rows(inFile: $0, query: "select name, hex(encrypted_value) from cookies where (host_key = 'claude.ai' or host_key like '%.claude.ai') and name in (\(names))")
            }
            guard !rows.isEmpty else { return .missing }
            let version = withCopy(of: path) {
                SQLite.rows(inFile: $0, query: "select value from meta where key = 'version'")
            }.first?.first.flatMap { $0 }.flatMap { Int($0) } ?? 0
            let password: Data
            switch Keychain.readSafeStorage(service: service, interactive: interactive) {
            case .password(let data): password = data
            case .refused: return .refused
            case .missing: return .missing
            }
            let key = ChromiumSafeStorage.deriveKey(password: password)
            for row in rows {
                guard let name = row[0], let hex = row[1], let sealed = Data(fromHex: hex),
                      let value = ChromiumSafeStorage.decrypt(sealed, key: key, stripHashPrefix: version >= 24),
                      let text = String(data: value, encoding: .utf8)
                else { continue }
                cookies[name] = text
            }
        }
        return cookies["sessionKey"] == nil ? .missing : .session(cookies)
    }

    // MARK: - Usage

    public struct WebUsage {
        public let windows: [WindowSnapshot]
        public let identity: AccountIdentity
    }

    static func cookieHeader(_ cookies: [String: String]) -> String {
        wanted.compactMap { name in cookies[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
    }

    /// One-shot diagnostics: per-source lookup result and endpoint statuses.
    /// Never prints cookie values, only lengths and presences.
    public static func debugDescription() async -> String {
        var out = sources().map { source -> String in
            switch read(source, interactive: false) {
            case .missing: return "\(source.name): no sessionKey"
            case .refused: return "\(source.name): keychain refused"
            case .session(let cookies):
                let cf = cookies["cf_clearance"] != nil ? "cf✓" : "cf✗"
                return "\(source.name): sessionKey[\(cookies["sessionKey"]?.count ?? 0)] \(cf) org=\(cookies["lastActiveOrg"] ?? "-")"
            }
        }.joined(separator: "\n")
        // First working session: endpoint statuses.
        for source in sources() {
            if case .session(let cookies) = read(source, interactive: false) {
                // Cloudflare may bind cf_clearance to the browser's TLS
                // fingerprint; try progressively minimal cookie sets.
                let combos: [(String, String)] = [
                    ("all", cookieHeader(cookies)),
                    ("no-cf", cookies.filter { $0.key != "cf_clearance" && $0.key != "__ssid" }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")),
                    ("sessionKey-only", "sessionKey=\(cookies["sessionKey"] ?? "")"),
                ]
                for (label, header) in combos {
                    let headers = browserHeaders(cookieHeader: header)
                    if let resp = try? await SimpleHTTP.request(method: "GET", url: URL(string: "\(origin)/api/organizations")!, headers: headers) {
                        out += "\n\(source.name) [\(label)] /api/organizations -> HTTP \(resp.status)"
                        if resp.status == 200 { out += " ✓" }
                    }
                }
                let headers = browserHeaders(cookieHeader: cookieHeader(cookies))
                if let resp = try? await SimpleHTTP.request(method: "GET", url: URL(string: "\(origin)/api/organizations")!, headers: headers) {
                    out += "\n\(source.name) /api/organizations -> HTTP \(resp.status)"
                    if resp.status == 200,
                       let list = try? JSONSerialization.jsonObject(with: resp.data) as? [[String: Any]],
                       let org = (list.first { $0["uuid"] as? String == cookies["lastActiveOrg"] } ?? list.first),
                       let uuid = org["uuid"] as? String {
                        out += " org=\(uuid.prefix(8))… tier=\(org["rate_limit_tier"] as? String ?? "-")"
                        if let usage = try? await SimpleHTTP.request(method: "GET", url: URL(string: "\(origin)/api/organizations/\(uuid)/usage")!, headers: headers) {
                            out += "\n\(source.name) /usage -> HTTP \(usage.status)"
                            if usage.status != 200 {
                                out += " \(usage.bodySnippet)"
                            }
                        }
                    }
                }
                break
            }
        }
        return out
    }

    /// Interactive pass for the Enable button: lets macOS prompt once per
    /// browser whose cookies are sealed (Safe Storage key), so background
    /// refreshes never need to. True if any usable sign-in was found.
    @discardableResult
    public static func authorize() -> Bool {
        var any = false
        for source in sources() {
            if case .session = read(source, interactive: true) { any = true }
        }
        return any
    }

    /// Finds the first working web sign-in and reads its usage windows.
    public static func fetch() async throws -> WebUsage {
        let candidates = sources()
        guard !candidates.isEmpty else {
            throw ProviderError.credential("no claude.ai browser sign-in found — sign in at claude.ai in a browser or the Claude app")
        }
        var lastFailure: ProviderError?
        for source in candidates {
            switch read(source, interactive: false) {
            case .missing:
                continue
            case .refused:
                lastFailure = ProviderError.credential("macOS asked before the browser's cookie key could be read — press 'Allow browser access' once")
            case .session(let cookies):
                do {
                    return try await usage(cookies: cookies, source: source.name)
                } catch let error as ProviderError {
                    lastFailure = error
                } catch {
                    lastFailure = .network(error.localizedDescription)
                }
            }
        }
        throw lastFailure ?? ProviderError.credential("no claude.ai browser sign-in found")
    }

    /// Cloudflare judges the whole request, not just the cookie: send the
    /// header shape claude.ai's own pages send.
    static func browserHeaders(cookieHeader: String) -> [String: String] {
        [
            "Cookie": cookieHeader,
            "User-Agent": userAgent,
            "Accept": "application/json",
            "Accept-Language": "en-US,en;q=0.9",
            "Referer": "\(origin)/",
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin",
        ]
    }

    static func usage(cookies: [String: String], source: String) async throws -> WebUsage {
        let header = wanted.compactMap { name in cookies[name].map { "\(name)=\($0)" } }.joined(separator: "; ")
        let headers = browserHeaders(cookieHeader: header)

        // Which organization the browser last had open, else the first.
        var orgID = cookies["lastActiveOrg"]
        var tier: String?
        if let resp = try? await SimpleHTTP.request(method: "GET", url: URL(string: "\(origin)/api/organizations")!, headers: headers),
           resp.status == 200,
           let list = try? JSONSerialization.jsonObject(with: resp.data) as? [[String: Any]] {
            let pick = list.first { $0["uuid"] as? String == orgID } ?? list.first
            orgID = pick?["uuid"] as? String ?? orgID
            tier = pick?["rate_limit_tier"] as? String
        }
        guard let orgID else {
            throw ProviderError.credential("browser sign-in rejected — open claude.ai once to refresh it")
        }

        let resp = try await SimpleHTTP.request(
            method: "GET",
            url: URL(string: "\(origin)/api/organizations/\(orgID)/usage")!,
            headers: headers
        )
        guard resp.status == 200 else {
            throw ProviderError.credential("browser sign-in rejected — open claude.ai once to refresh it")
        }
        let windows = try ClaudeUsageSource.parseUsage(resp.data, fetchedAt: Date())

        // Account email, cached per session key in-memory only.
        var email: String?
        if let boot = try? await SimpleHTTP.request(method: "GET", url: URL(string: "\(origin)/api/bootstrap")!, headers: headers),
           boot.status == 200,
           let root = try? JSONSerialization.jsonObject(with: boot.data) as? [String: Any] {
            email = (root["account"] as? [String: Any])?["email_address"] as? String
        }
        return WebUsage(windows: windows, identity: AccountIdentity(email: email, plan: tier))
    }
}

extension Data {
    init?(fromHex hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var out = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            out.append(byte)
            index = next
        }
        self = out
    }
}
