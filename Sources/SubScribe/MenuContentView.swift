import SwiftUI
import AppKit
import SubScribeCore

struct MenuContentView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var licensing: LicensingService
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismissMenu
    @State private var launchOn = LaunchAtLogin.isEnabled
    @State private var launchError: String?
    @AppStorage("subscribe.welcome.dismissed") private var welcomeDismissed = false
    @State private var findings: [Discovery.Finding] = []

    var body: some View {
        if licensing.state == .trialExpired {
            VStack(alignment: .leading, spacing: 16) {
                UnlockView(licensing: licensing)
                HStack {
                    Spacer()
                    Button("Quit") {
                        NSApp.terminate(nil)
                    }
                    .keyboardShortcut("q", modifiers: .command)
                    .buttonStyle(.borderless)
                    .font(.subheadline)
                }
            }
            .padding(16)
            .frame(width: 360)
            .background(.ultraThinMaterial)
            .onAppear {
                Task { await store.refreshOnOpen() }
            }
        } else {
            licensedBody
        }
    }

    private var licensedBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !welcomeDismissed {
                welcomeCard
                Divider().padding(.leading, 76)
            }
            ForEach(store.enabledProviders) { provider in
                ProviderRow(provider: provider, store: store)
            }
            Divider()
                .padding(.leading, 76)
            Toggle("Launch at Login", isOn: launchBinding)
                .toggleStyle(.checkbox)
                .font(.subheadline)
            if let launchError {
                Text(launchError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            if case .trial(let daysLeft) = licensing.state {
                HStack(spacing: 6) {
                    Text("Trial · \(daysLeft) day\(daysLeft == 1 ? "" : "s") left")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Buy") {
                        NSWorkspace.shared.open(LicensingService.checkoutURL)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            HStack {
                Text(lastUpdatedText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Button("Manage Providers…") {
                    // The dropdown is a system-level panel: it floats above
                    // ALL normal windows no matter what we raise. Picking a
                    // menu command must close the menu first — then the
                    // window shows unobstructed.
                    dismissMenu()
                    openWindow(id: "providers")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        NSApp.activate(ignoringOtherApps: true)
                        NSApp.windows
                            .first { $0.title == "Providers" }?
                            .makeKeyAndOrderFront(nil)
                    }
                }
                .buttonStyle(.borderless)
                Button("Refresh") {
                    Task { await store.refresh() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .buttonStyle(.borderless)
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
                .buttonStyle(.borderless)
            }
            .font(.subheadline)
        }
        .padding(12)
        .frame(width: 360)
        .background(.ultraThinMaterial)
        .onAppear {
            if findings.isEmpty { findings = Discovery.scan() }
            Task { await store.refreshOnOpen() }
        }
    }

    /// Zero-config moment: what was found signed-in on this Mac (prompt-free scan).
    private var welcomeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Welcome to SubScribe")
                .font(.subheadline.weight(.semibold))
            let found = findings.filter(\.present).map(\.hint)
            Text(found.isEmpty
                 ? "No signed-in tools found. Sign in to Claude Code or Codex, or add a Z.ai key below."
                 : "Found signed-in on this Mac: \(found.joined(separator: ", ")).")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Got it") {
                welcomeDismissed = true
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { launchOn },
            set: { enabled in
                do {
                    try LaunchAtLogin.setEnabled(enabled)
                    launchOn = enabled
                    launchError = nil
                } catch {
                    launchOn = false
                    launchError = "Launch at Login unavailable: \(error.localizedDescription)"
                }
            }
        )
    }

    private var lastUpdatedText: String {
        guard let latest = store.providers.compactMap(\.lastChecked).max() else {
            return "Checking…"
        }
        return "Updated \(Fmt.relativeUpdated(latest))"
    }
}

struct ProviderRow: View {
    let provider: ProviderState
    let store: UsageStore
    @State private var pendingRemove = false

    private var statusSymbol: String? {
        switch provider.status {
        case .signedOut: return "person.crop.circle.badge.xmark"
        case .failed: return "exclamationmark.triangle"
        case .stale: return "clock.arrow.circlepath"
        default: return nil
        }
    }

    var body: some View {
        if pendingRemove {
            removeConfirm
        } else {
            row
        }
    }

    /// Inline confirmation shown after clicking the row's ✕: destructive
    /// action, explicit second click, nothing can happen by accident.
    private var removeConfirm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Remove \(provider.name) from the dropdown?")
                .font(.subheadline.weight(.semibold))
            if Self.keySetupSpecs[Self.baseID(provider.id)] != nil {
                Text("Its saved key stays in your Keychain; re-enable anytime in Manage Providers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Re-enable anytime in Manage Providers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Remove", role: .destructive) {
                    store.setEnabled(provider.id, false)
                    pendingRemove = false
                }
                .controlSize(.small)
                Button("Cancel") {
                    pendingRemove = false
                }
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, 44)
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            RingView(provider: provider)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.name)
                    .font(.subheadline.weight(.semibold))
                    .help(provider.name)
                if let label = provider.account?.label {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .help(label)
                }
                switch provider.status {
                case .signedOut:
                    if let keySpec = Self.keySetupSpecs[Self.baseID(provider.id)] {
                        KeySetupView(provider: provider, store: store, spec: keySpec, instance: Self.instanceName(provider.id))
                    } else {
                        statusText("Not signed in — open \(cliHint) to log in")
                        if provider.id == "claude" {
                            BrowserFallbackSection(store: store)
                        }
                    }
                case .failed(let message) where provider.windows.isEmpty:
                    statusText(message)
                default:
                    if let credits = provider.credits {
                        let line = Fmt.creditLine(credits)
                        Text(line)
                            .font(.subheadline)
                            .monospacedDigit()
                            .help(line)
                    }
                    ForEach(provider.windows) { window in
                        let line = Fmt.windowLine(window)
                        Text(line)
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(provider.status == .stale ? Color.secondary : Color.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(line)
                    }
                    if provider.windows.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Checking…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if provider.status == .stale {
                        statusText("stale · checked \(provider.lastChecked.map { Fmt.clockTime($0) } ?? "never")")
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                pendingRemove = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Remove from dropdown")
        }
        .accessibilityElement(children: .combine)
    }

    /// Secondary status line with a leading SF Symbol (state must not rely on color alone).
    @ViewBuilder
    private func statusText(_ line: String) -> some View {
        HStack(spacing: 5) {
            if let statusSymbol {
                Image(systemName: statusSymbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(line)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .help(line)
        }
    }

    private var cliHint: String {
        provider.id == "claude" ? "Claude Code" : "Codex"
    }

    /// Paste-a-key providers and what their key looks like.
    static let keySetupSpecs: [String: KeySetupSpec] = [
        "zai": KeySetupSpec(placeholder: "GLM Coding Plan key (id.secret)", hint: "From z.ai → Manage API keys · stored in Keychain"),
        "openrouter": KeySetupSpec(placeholder: "sk-or-v1-…", hint: "From openrouter.ai/keys · stored in Keychain"),
        "dataforseo": KeySetupSpec(placeholder: "login:password", hint: "From dataforseo.com → API access · stored in Keychain"),
    ]
}

struct KeySetupSpec {
    let placeholder: String
    let hint: String
}

extension ProviderRow {
    /// "openrouter.company" -> "openrouter"; "codex" -> "codex".
    static func baseID(_ id: String) -> String {
        String(id.split(separator: ".").first ?? Substring(id))
    }

    /// "openrouter.company" -> "company"; plain ids -> "default".
    static func instanceName(_ id: String) -> String {
        let parts = id.split(separator: ".", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : "default"
    }
}

/// Opt-in browser sign-in for Claude, with full disclosure before enabling:
/// what is read, from where, and the one-time macOS prompts it triggers.
struct BrowserFallbackSection: View {
    let store: UsageStore
    @State private var expanded = false
    @State private var enabled = BrowserFallback.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if enabled {
                HStack(spacing: 5) {
                    Image(systemName: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Using browser sign-in (claude.ai)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Turn off") {
                        BrowserFallback.isEnabled = false
                        enabled = false
                        Task { await store.refresh(id: "claude") }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            } else if expanded {
                Text("Reads the claude.ai session cookie from the Claude app or a browser (Chrome, Edge, Brave, Arc, Vivaldi, Firefox). Enabling asks macOS once for permission to read that browser's data and its Safe Storage keychain item — macOS will show those prompts when you press Enable. Cookies stay in memory and are sent nowhere but claude.ai. Works while Claude Code is not signed in.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Enable") {
                        // Prompts now, while the user just read the disclosure —
                        // not later from a background refresh.
                        _ = ClaudeWebSession.authorize()
                        BrowserFallback.isEnabled = true
                        enabled = true
                        Task { await store.refresh(id: "claude") }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button("Cancel") {
                        expanded = false
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
            } else {
                Button("Use browser sign-in instead…") {
                    expanded = true
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
    }
}

/// Inline paste-a-key entry, saved to Keychain only after the provider's API
/// accepts it. Password inputs always get a show/hide toggle.
struct KeySetupView: View {
    let provider: ProviderState
    let store: UsageStore
    let spec: KeySetupSpec
    var instance: String = "default"
    @State private var keyText = ""
    @State private var reveal = false
    @State private var isValidating = false
    @State private var validationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(provider.name) API key")
                .font(.subheadline.weight(.medium))
            HStack(spacing: 6) {
                Group {
                    if reveal {
                        TextField(spec.placeholder, text: $keyText)
                    } else {
                        SecureField(spec.placeholder, text: $keyText)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                Button(reveal ? "Hide" : "Show") {
                    reveal.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button(isValidating ? "Validating…" : "Save") {
                    let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, !isValidating else { return }
                    isValidating = true
                    validationError = nil
                    Task {
                        // Ping the provider with the candidate key first; only
                        // store keys the API accepts, so a typo can't clobber a
                        // working one.
                        do {
                            let base = ProviderRow.baseID(provider.id)
                            try await Self.validate(base, key: trimmed)
                            Self.persist(base, instance: instance, key: trimmed)
                            keyText = ""
                            await store.refresh(id: provider.id)
                        } catch let error as ProviderError {
                            validationError = error.displayMessage
                        } catch {
                            validationError = "\(error)"
                        }
                        isValidating = false
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isValidating)
            }
            if let validationError {
                Text("Key rejected: \(validationError)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text(spec.hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    static func validate(_ providerID: String, key: String) async throws {
        switch providerID {
        case "zai":
            try await ZaiUsageSource().validate(key)
        case "openrouter":
            _ = try await OpenRouterUsageSource().fetchCredits(key: key)
        case "dataforseo":
            _ = try await DataForSEOUsageSource().fetchCredits(key: key)
        default:
            throw ProviderError.parse("unknown provider \(providerID)")
        }
    }

    static func persist(_ providerID: String, instance: String, key: String) {
        if providerID == "zai" {
            ZaiKeyStore.save(key)
        } else {
            APIKeyStore.save(providerID, instance: instance, key)
        }
    }
}
