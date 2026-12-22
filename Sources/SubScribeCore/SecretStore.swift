import Foundation

/// Development secret storage: a local JSON file instead of the Keychain.
///
/// Every rebuild re-signs the binary, so macOS treats the app as a stranger
/// asking for the same keychain items — a permission prompt per item, per
/// launch. In development that is pure friction. When active, all reads and
/// writes of secret items go to a plain file under Application Support;
/// reads of items the file doesn't have yet fall through to the real
/// Keychain once (one last round of prompts) and are then cached, so the
/// second launch onwards is silent.
///
/// Activation:
/// - DEBUG builds: always on.
/// - Release builds: opt-in flag for local development —
///   `defaults write com.azukisoft.devFileSecrets -bool true`.
///   Production builds never set it, so they use the Keychain.
///
/// The file is 0600 and contains live credentials: dev machines only.
enum SecretStore {
    static let fileBacked: Bool = {
        #if DEBUG
        return true
        #else
        return UserDefaults.standard.bool(forKey: "devFileSecrets")
        #endif
    }()

    static let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SubScribe", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("dev-secrets.json")
    }()

    private static let lock = NSLock()

    // MARK: Routing (called from the Keychain enum)

    /// Cached copy for a service, when the file store is active.
    static func cached(service: String) -> Data? {
        guard fileBacked else { return nil }
        return load()[service].flatMap { Data(base64Encoded: $0) }
    }

    /// Remembers a successful Keychain read so it never prompts again.
    static func cache(service: String, data: Data) {
        guard fileBacked else { return }
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        all[service] = data.base64EncodedString()
        saveLocked(all)
    }

    static func store(service: String, data: Data) {
        guard fileBacked else { return }
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        all[service] = data.base64EncodedString()
        saveLocked(all)
    }

    static func contains(service: String) -> Bool {
        guard fileBacked else { return false }
        return load()[service] != nil
    }

    static func remove(service: String) {
        guard fileBacked else { return }
        lock.lock(); defer { lock.unlock() }
        var all = loadLocked()
        all.removeValue(forKey: service)
        saveLocked(all)
    }

    static func services(prefix: String) -> [String] {
        guard fileBacked else { return [] }
        return load().keys.filter { $0.hasPrefix(prefix) }.sorted()
    }

    // MARK: File I/O (caller holds `lock` for saveLocked)

    private static func load() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()
    }

    private static func loadLocked() -> [String: String] {
        guard let data = FileManager.default.contents(atPath: fileURL.path),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return dict
    }

    private static func saveLocked(_ secrets: [String: String]) {
        guard let data = try? JSONEncoder().encode(secrets) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        // completeFileProtection is FileVault-at-rest only; the mode is
        // still the default 644 without this.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
