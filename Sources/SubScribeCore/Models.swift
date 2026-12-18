import Foundation

/// A recurring quota period on a Provider. Session (5h rolling) or Weekly (7d).
public enum WindowKind: String, Codable, CaseIterable, Sendable {
    case session
    case weekly

    public var displayName: String {
        switch self {
        case .session: return "Session"
        case .weekly: return "Weekly"
        }
    }
}

/// One reading of a Usage Window: its Utilization and Reset Time.
public struct WindowSnapshot: Identifiable, Sendable, Equatable {
    /// Percent of the window's quota consumed, clamped to 0...100.
    public let utilization: Double
    public let kind: WindowKind
    public let resetsAt: Date?
    public let windowSeconds: Double?
    public let fetchedAt: Date

    public init(kind: WindowKind, utilization: Double, resetsAt: Date?, windowSeconds: Double?, fetchedAt: Date) {
        self.utilization = min(max(utilization, 0), 100)
        self.kind = kind
        self.resetsAt = resetsAt
        self.windowSeconds = windowSeconds
        self.fetchedAt = fetchedAt
    }

    public var id: WindowKind { kind }
}

public enum ProviderStatus: Sendable, Equatable {
    case checking
    case ok
    /// Has last-good windows; latest fetch failed or is rate-limited.
    case stale
    case signedOut
    case failed(String)
}

public struct ProviderState: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public var windows: [WindowSnapshot]
    public var status: ProviderStatus
    public var lastChecked: Date?
    /// Email + plan from the provider's own tokens, when it carries them.
    public var account: AccountIdentity?
    /// Prepaid balance, for credit-based providers (no Usage Windows).
    public var credits: CreditBalance?

    public init(id: String, name: String, windows: [WindowSnapshot] = [], status: ProviderStatus = .checking, lastChecked: Date? = nil, account: AccountIdentity? = nil, credits: CreditBalance? = nil) {
        self.id = id
        self.name = name
        self.windows = windows
        self.status = status
        self.lastChecked = lastChecked
        self.account = account
        self.credits = credits
    }
}

/// A prepaid allowance that depletes as used and never resets — OpenRouter
/// credits, DataForSEO funds. Displayed as remaining + used-of-total.
public struct CreditBalance: Sendable, Equatable {
    /// Amount already spent, in `currency` units.
    public let used: Double
    /// Total ever granted; nil for pure pay-as-you-go balances.
    public let total: Double?
    public let currency: String

    public init(used: Double, total: Double?, currency: String = "USD") {
        self.used = used
        self.total = total
        self.currency = currency
    }

    /// Percent of the grant consumed; nil without a total.
    public var utilization: Double? {
        guard let total, total > 0 else { return nil }
        return min(max(used / total, 0), 1) * 100
    }

    public var remaining: Double? {
        guard let total else { return nil }
        return max(total - used, 0)
    }
}

/// Who is signed in, read from the provider's own token claims (JWT id_token,
/// quota response plan level). Display only.
public struct AccountIdentity: Sendable, Equatable {
    public let email: String?
    public let plan: String?

    public init(email: String? = nil, plan: String? = nil) {
        self.email = email
        self.plan = plan
    }

    /// "Pro · a@b.com" / "Pro" / "a@b.com" / nil
    public var label: String? {
        switch (plan?.capitalized, email) {
        case let (p?, e?): return "\(p) · \(e)"
        case let (p?, nil): return p
        case let (nil, e?): return e
        default: return nil
        }
    }
}

public enum ProviderError: Error, Sendable {
    case signedOut
    case credential(String)
    case rateLimited(retryAfter: TimeInterval?)
    case http(Int, String)
    case network(String)
    case parse(String)

    public var displayMessage: String {
        switch self {
        case .signedOut:
            return "not signed in"
        case .credential(let msg):
            return "credential: \(msg)"
        case .rateLimited:
            return "rate limited by provider"
        case .http(let status, let body):
            return "HTTP \(status)\(body.isEmpty ? "" : ": \(body)")"
        case .network(let msg):
            return "network: \(msg)"
        case .parse(let msg):
            return "parse: \(msg)"
        }
    }
}

/// Marker interface for anything that can fetch one Provider's Usage Windows.
public protocol ProviderSource: Sendable {
    var id: String { get }
    var name: String { get }
    func fetch() async throws -> [WindowSnapshot]
    /// Optional: account email + plan from the provider's own tokens.
    func accountIdentity() async -> AccountIdentity?
    /// Optional: prepaid balance instead of Usage Windows (credit providers).
    func fetchCredits() async throws -> CreditBalance?
}

extension ProviderSource {
    public func accountIdentity() async -> AccountIdentity? { nil }
    public func fetchCredits() async throws -> CreditBalance? { nil }
}
