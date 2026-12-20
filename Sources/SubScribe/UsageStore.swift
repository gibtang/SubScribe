import Foundation
import SubScribeCore

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var providers: [ProviderState]
    /// Background poll cadence (dropdown closed).
    let pollInterval: TimeInterval = 300

    private var sources: [String: any ProviderSource] = [:]
    private var lastOpenRefresh: Date?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        providers = []
        syncProviderList()
    }

    // MARK: - Enabled providers (dropdown shows only these)

    private static let enabledKey = "subscribe.enabledProviders"

    func isEnabled(_ id: String) -> Bool {
        guard let saved = defaults.stringArray(forKey: Self.enabledKey) else { return true }
        return saved.contains(id)
    }

    func setEnabled(_ id: String, _ on: Bool) {
        var saved = defaults.stringArray(forKey: Self.enabledKey) ?? providers.map(\.id)
        if on {
            if !saved.contains(id) { saved.append(id) }
        } else {
            saved.removeAll { $0 == id }
        }
        defaults.set(saved, forKey: Self.enabledKey)
        if on { Task { await refresh(id: id) } }
    }

    /// The dropdown rows: enabled providers (multi-account Claude extras
    /// follow their base id so they never orphan).
    var enabledProviders: [ProviderState] {
        providers.filter { isEnabled($0.id) || ($0.id.hasPrefix("claude.") && isEnabled("claude")) }
    }

    /// Re-runs provider discovery (new accounts, snapshots, instances).
    func resync() {
        syncProviderList()
    }

    /// "N providers · N enabled · N active"
    var providerSummary: String {
        let on = providers.filter { isEnabled($0.id) }.count
        let ready = providers.filter { !$0.windows.isEmpty || $0.credits != nil }.count
        return "\(providers.count) providers · \(on) enabled · \(ready) active"
    }

    /// Rebuilds the provider list: base providers plus any additional Claude
    /// sign-ins discovered in the Keychain (prompt-free). Keeps existing state.
    private func syncProviderList() {
        var list: [any ProviderSource] = [
            ClaudeUsageSource(), CodexUsageSource(), ZaiUsageSource(),
            OpenRouterUsageSource(), DataForSEOUsageSource(),
        ]
        let extras = Discovery.claudeServices().filter { $0 != Discovery.claudeService }
        for (index, service) in extras.enumerated() {
            list.append(ClaudeUsageSource(service: service, displayName: "Claude \(index + 2)"))
        }
        // Named paste-key accounts (e.g. OpenRouter company + personal).
        for base in ["openrouter", "dataforseo"] {
            for instance in APIKeyStore.instances(of: base) {
                let source = base == "openrouter"
                    ? OpenRouterUsageSource(instance: instance) as any ProviderSource
                    : DataForSEOUsageSource(instance: instance) as any ProviderSource
                list.append(source)
            }
        }
        // Stored GPT accounts (captured CLI sign-ins). The live sign-in
        // already has its own row; show a snapshot only while the CLI is
        // signed in with a different account.
        for snapshot in CodexAccountStore.list()
        where !CodexAccountStore.isLiveAccount(snapshot.accountID) {
            list.append(CodexSnapshotUsageSource(snapshot: snapshot))
        }
        var map: [String: any ProviderSource] = [:]
        for source in list { map[source.id] = source }
        sources = map
        providers = list.map { source in
            providers.first { $0.id == source.id } ?? ProviderState(id: source.id, name: source.name)
        }
    }

    /// Server-imposed pause (Retry-After), persisted so it survives relaunches.
    func blockedUntil(_ id: String) -> Date? {
        let stamp = defaults.double(forKey: "blockedUntil.\(id)")
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    private func setBlocked(_ id: String, until: Date?) {
        if let until {
            defaults.set(until.timeIntervalSince1970, forKey: "blockedUntil.\(id)")
        } else {
            defaults.removeObject(forKey: "blockedUntil.\(id)")
        }
    }

    func refresh(id: String? = nil) async {
        if id == nil { syncProviderList() }
        let ids = id.map { [$0] } ?? providers.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            for one in ids {
                group.addTask { await self.fetchOne(one) }
            }
        }
    }

    /// Refresh triggered by opening the dropdown; floored to one per minute.
    func refreshOnOpen() async {
        if let last = lastOpenRefresh, Date().timeIntervalSince(last) < 60 { return }
        lastOpenRefresh = Date()
        await refresh()
    }

    private func fetchOne(_ id: String) async {
        guard let source = sources[id],
              let index = providers.firstIndex(where: { $0.id == id })
        else { return }
        if let blocked = blockedUntil(id), Date() < blocked { return }
        do {
            if let credits = try await source.fetchCredits() {
                providers[index].credits = credits
                providers[index].windows = []
                providers[index].status = .ok
                providers[index].lastChecked = Date()
                setBlocked(id, until: nil)
                return
            }
            let windows = try await source.fetch()
            providers[index].windows = windows
            providers[index].credits = nil
            providers[index].status = .ok
            providers[index].lastChecked = Date()
            providers[index].account = await source.accountIdentity()
            setBlocked(id, until: nil)
        } catch let error as ProviderError {
            apply(error, index: index, id: id)
        } catch {
            apply(.network(error.localizedDescription), index: index, id: id)
        }
    }

    private func apply(_ error: ProviderError, index: Int, id: String) {
        switch error {
        case .signedOut:
            providers[index].status = .signedOut
            providers[index].windows = []
        case .rateLimited(let retryAfter):
            // Honor the deadline; keep last-good windows on screen, marked stale.
            let seconds = min(max(retryAfter ?? 300, 60), 3600)
            setBlocked(id, until: Date().addingTimeInterval(seconds))
            providers[index].status = providers[index].windows.isEmpty ? .failed(error.displayMessage) : .stale
        default:
            providers[index].status = providers[index].windows.isEmpty ? .failed(error.displayMessage) : .stale
        }
    }

    /// Tightest Utilization across every visible window — drives the idle icon.
    var worstUtilization: Double? {
        let windows = providers.flatMap(\.windows).map(\.utilization)
        let credits = providers.compactMap(\.credits).compactMap(\.utilization)
        return (windows + credits).max()
    }
}
