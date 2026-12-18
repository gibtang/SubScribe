import Foundation
import Security

/// Where the app is sold; each Channel decides how "unlocked" is proven.
/// Direct is the only live channel today — Setapp and App Store arrive as
/// separate build flavors (see docs/adr/0001).
public enum Channel {
    case direct
    case appStore
    case setapp

    public static let current: Channel = .direct
}

/// Keychain-backed trial + license state for the Direct channel.
/// Items are created by SubScribe itself, so reads never prompt.
@MainActor
public final class LicensingService: ObservableObject {
    public enum State: Equatable {
        case trial(daysLeft: Int)
        case trialExpired
        case licensed
    }

    @Published public private(set) var state: State = .trialExpired
    @Published public private(set) var activationError: String?

    public static let trialLengthDays = 30
    public static let revalidationInterval: TimeInterval = 7 * 86400
    /// Lemon Squeezy checkout for the lifetime license; updated when the product goes live.
    public static let checkoutURL = URL(string: "https://gibtang.lemonsqueezy.com")!

    private static let trialService = "SubScribe-trial-start"
    private static let licenseService = "SubScribe-license"

    public init() {
        refreshState(now: Date())
    }

    public func refreshState(now: Date = Date()) {
        if license() != nil {
            state = .licensed
            return
        }
        let started = trialStart()
        let daysLeft = Self.trialDaysLeft(from: started, now: now)
        state = daysLeft > 0 ? .trial(daysLeft: daysLeft) : .trialExpired
    }

    /// Days left in the trial: 30 counting down; 0 means expired.
    public static func trialDaysLeft(from startedAt: Date, now: Date = Date()) -> Int {
        let elapsedDays = Int(now.timeIntervalSince(startedAt) / 86400)
        return max(trialLengthDays - elapsedDays, 0)
    }

    // MARK: - Trial

    public func trialStart() -> Date {
        if let data = try? Keychain.read(service: Self.trialService),
           let date = String(data: data, encoding: .utf8).flatMap({ TimeInterval($0) }) {
            return Date(timeIntervalSince1970: date)
        }
        // Legacy "Usager" items from before the rename; migrate on first read.
        if let data = try? Keychain.read(service: "Usager-trial-start"),
           let date = String(data: data, encoding: .utf8).flatMap({ TimeInterval($0) }) {
            _ = Keychain.write(service: Self.trialService, data: Data("\(date)".utf8))
            return Date(timeIntervalSince1970: date)
        }
        let now = Date()
        _ = Keychain.write(service: Self.trialService, data: Data("\(now.timeIntervalSince1970)".utf8))
        return now
    }

    /// Dev tool: backdate the trial start to exercise expiry paths.
    public func setTrialStart(daysAgo: Int) {
        let date = Date().addingTimeInterval(-Double(daysAgo) * 86400)
        _ = Keychain.write(service: Self.trialService, data: Data("\(date.timeIntervalSince1970)".utf8))
        refreshState()
    }

    // MARK: - License

    public struct LicenseRecord: Equatable {
        public let key: String
        public let instanceID: String
        public let activatedAt: Date
        public var lastValidatedAt: Date
    }

    private func license() -> LicenseRecord? {
        func parse(_ data: Data) -> LicenseRecord? {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let key = obj["key"] as? String,
                  let instance = obj["instanceID"] as? String
            else { return nil }
            return LicenseRecord(
                key: key,
                instanceID: instance,
                activatedAt: obj["activatedAt"].flatMap { Date(timeIntervalSince1970: JSONNum.double($0) ?? 0) } ?? Date(),
                lastValidatedAt: obj["lastValidatedAt"].flatMap { Date(timeIntervalSince1970: JSONNum.double($0) ?? 0) } ?? Date(timeIntervalSince1970: 0)
            )
        }
        if let data = try? Keychain.read(service: Self.licenseService), let record = parse(data) {
            return record
        }
        // Legacy "Usager" item from before the rename; migrate on first read.
        guard let data = try? Keychain.read(service: "Usager-license"), let record = parse(data) else { return nil }
        saveLicense(record)
        return record
    }

    private func saveLicense(_ record: LicenseRecord) {
        let obj: [String: Any] = [
            "key": record.key,
            "instanceID": record.instanceID,
            "activatedAt": record.activatedAt.timeIntervalSince1970,
            "lastValidatedAt": record.lastValidatedAt.timeIntervalSince1970,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            _ = Keychain.write(service: Self.licenseService, data: data)
        }
    }

    public func clearLicense() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.licenseService,
        ]
        SecItemDelete(query as CFDictionary)
        refreshState()
    }

    /// Activate a Lemon Squeezy license key on this Mac. Online, once.
    public func activate(key: String) async {
        activationError = nil
        do {
            let result = try await LemonSqueezy.activate(key: key, instanceName: Hostname.current())
            saveLicense(LicenseRecord(
                key: result.key,
                instanceID: result.instanceID,
                activatedAt: Date(),
                lastValidatedAt: Date()
            ))
            refreshState()
        } catch let error as ProviderError {
            activationError = error.displayMessage
        } catch {
            activationError = "\(error)"
        }
    }

    /// Weekly background revalidation: revokes refunded keys; network errors
    /// never lock a licensed user out.
    public func revalidateIfNeeded(now: Date = Date()) async {
        guard var record = license(),
              now.timeIntervalSince(record.lastValidatedAt) > Self.revalidationInterval
        else { return }
        do {
            let valid = try await LemonSqueezy.validate(key: record.key, instanceID: record.instanceID)
            if valid {
                record.lastValidatedAt = now
                saveLicense(record)
            } else {
                clearLicense()
            }
        } catch {
            // Offline or provider hiccup — keep the license, retry next cycle.
        }
    }
}

/// Lemon Squeezy public license endpoints (the license key itself is the secret;
/// these require no store API token).
public enum LemonSqueezy {
    /// LS serializes ids inconsistently across payloads — accept both shapes.
    static func idString(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
    public struct Activation: Equatable {
        public let key: String
        public let instanceID: String
    }

    static func activate(key: String, instanceName: String) async throws -> Activation {
        let body = try JSONSerialization.data(withJSONObject: [
            "license_key": key,
            "instance_name": instanceName,
        ])
        let resp = try await SimpleHTTP.request(
            method: "POST",
            url: URL(string: "https://api.lemonsqueezy.com/v1/licenses/activate")!,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body
        )
        let obj = (try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any]) ?? [:]
        if resp.status == 200, (obj["activated"] as? Bool) == true,
           let instance = obj["instance"] as? [String: Any],
           let instanceID = Self.idString(instance["id"]) {
            return Activation(key: key, instanceID: instanceID)
        }
        throw ProviderError.credential(obj["error"] as? String ?? "activation failed (status \(resp.status))")
    }

    static func validate(key: String, instanceID: String) async throws -> Bool {
        let body = try JSONSerialization.data(withJSONObject: [
            "license_key": key,
            "instance_id": instanceID,
        ])
        let resp = try await SimpleHTTP.request(
            method: "POST",
            url: URL(string: "https://api.lemonsqueezy.com/v1/licenses/validate")!,
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: body
        )
        let obj = (try? JSONSerialization.jsonObject(with: resp.data) as? [String: Any]) ?? [:]
        guard resp.status == 200 else {
            if resp.status == 404 || resp.status == 400 { return false }
            throw ProviderError.http(resp.status, resp.bodySnippet)
        }
        return (obj["valid"] as? Bool) == true
    }
}

enum Hostname {
    static func current() -> String {
        let raw = ProcessInfo.processInfo.hostName
        let name = raw.hasSuffix(".local") ? String(raw.dropLast(".local".count)) : raw
        return "SubScribe — \(name)"
    }
}
