import SwiftUI
import SubScribeCore

/// QuotaBar-style provider management: an accordion of every provider with an
/// enable switch, a status pill, and — expanded — the credential editor,
/// console link, and a cache-busting connection test.
struct ProvidersSettingsView: View {
    @ObservedObject var store: UsageStore
    @State private var expanded: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.providerSummary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            VStack(spacing: 6) {
                ForEach(store.providers) { provider in
                    ProviderSettingsRow(
                        store: store,
                        provider: provider,
                        isExpanded: expanded == provider.id,
                        onToggle: { expanded = expanded == provider.id ? nil : provider.id }
                    )
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(minWidth: 460, minHeight: 420)
        .background(.ultraThinMaterial)
        .onAppear {
            Task { await store.refresh() }
            // Belt and braces: the dropdown may still hold key status.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows
                    .first { $0.title == "Providers" }?
                    .makeKeyAndOrderFront(nil)
            }
        }
    }
}

struct ProviderSettingsRow: View {
    @ObservedObject var store: UsageStore
    let provider: ProviderState
    let isExpanded: Bool
    let onToggle: () -> Void
    @State private var testing = false
    @State private var testResult: String?
    @State private var pendingOff = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                editor
                    .padding(.top, 10)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isExpanded ? Color.primary.opacity(0.04) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .animation(.snappy(duration: 0.2), value: isExpanded)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 10)
            RingView(provider: provider)
                .scaleEffect(0.5)
                .frame(width: 32, height: 32)
            Text(provider.name)
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 8)
            statusPill
                .frame(width: 72, alignment: .leading)
            Toggle("", isOn: Binding(
                get: { store.isEnabled(provider.id) },
                set: { on in
                    if on {
                        store.setEnabled(provider.id, true)
                        // On + nothing to read: open the row so the next thing
                        // seen is how to sign in, not a spinner that errors.
                        if provider.windows.isEmpty, provider.credits == nil, provider.status != .ok {
                            onToggle()
                        }
                    } else {
                        // Disable is confirmed, never instant: the dropdown is
                        // the product surface, and keys may be involved.
                        pendingOff = true
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .help("Show in the menu bar dropdown")
        }
        .confirmationDialog(
            "Remove \(provider.name) from the menu bar?",
            isPresented: $pendingOff,
            titleVisibility: .visible
        ) {
            Button("Remove from Menu Bar", role: .destructive) {
                store.setEnabled(provider.id, false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let hasKey = ProviderRow.keySetupSpecs[ProviderRow.baseID(provider.id)] != nil
            return Text(hasKey
                ? "It stops appearing in the dropdown; its saved key stays in your Keychain. Re-enable anytime."
                : "It stops appearing in the dropdown. You can re-enable it anytime.")
        }
    }

    private var statusPill: some View {
        let text: String
        let tone: Color
        if !store.isEnabled(provider.id) {
            text = "Off"; tone = .secondary
        } else if !provider.windows.isEmpty || provider.credits != nil {
            text = ProviderRow.keySetupSpecs[provider.id] == nil ? "Auto" : "Key"
            tone = .green
        } else if case .failed = provider.status {
            text = "Error"; tone = .red
        } else {
            text = "Set up"; tone = .orange
        }
        return Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(tone)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().strokeBorder(tone.opacity(0.5), lineWidth: 1))
    }

    @ViewBuilder
    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let spec = ProviderRow.keySetupSpecs[ProviderRow.baseID(provider.id)] {
                KeySetupView(provider: provider, store: store, spec: spec, instance: ProviderRow.instanceName(provider.id))
                if provider.id == ProviderRow.baseID(provider.id) {
                    InstanceManagerView(baseID: provider.id, store: store)
                } else {
                    RemoveInstanceButton(store: store, providerID: provider.id, base: ProviderRow.baseID(provider.id))
                }
            } else if provider.id == "codex" {
                statusText
                CodexAccountCaptureView(store: store)
            } else if provider.id.hasPrefix("codex.") {
                StoredCodexAccountView(store: store, providerID: provider.id)
            } else {
                statusText
            }
            HStack(spacing: 10) {
                Button {
                    testing = true
                    testResult = nil
                    Task {
                        await store.refresh(id: provider.id)
                        testing = false
                        switch provider.status {
                        case .ok:
                            testResult = provider.credits != nil
                                ? "✓ credits read"
                                : "✓ usage read (\(provider.windows.count) windows)"
                        case .signedOut:
                            testResult = "✗ not signed in"
                        case .failed(let message):
                            testResult = "✗ \(message)"
                        case .stale:
                            testResult = "✗ stale — last check failed, keeping last-good figures"
                        default:
                            testResult = nil
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if testing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "bolt.horizontal").font(.system(size: 9, weight: .semibold))
                        }
                        Text(testing ? "Testing…" : "Test connection")
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(testing)
                if let url = Self.consoleURL(provider.id) {
                    Button("Console ↗") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(url.absoluteString)
                }
                if let testResult {
                    Text(testResult)
                        .font(.system(size: 11))
                        .foregroundStyle(testResult.hasPrefix("✓") ? Color.green : Color.red)
                }
            }
        }
    }

    @ViewBuilder
    private var statusText: some View {
        switch provider.status {
        case .signedOut:
            Text("Sign in to \(provider.name == "Claude" ? "Claude Code" : "Codex") on this Mac — SubScribe picks it up automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.secondary)
        default:
            Text("Read automatically from this Mac's saved sign-in.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private struct RemoveInstanceButton: View {
        @ObservedObject var store: UsageStore
        let providerID: String
        let base: String

        var body: some View {
            Button("Remove this account") {
                APIKeyStore.removeInstance(base, ProviderRow.instanceName(providerID))
                store.resync()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(.red)
        }
    }

    /// "+ Add account" for paste-key providers: named instances (company,
    /// personal, …), each with its own validated key.
    private struct InstanceManagerView: View {
        let baseID: String
        @ObservedObject var store: UsageStore
        @State private var newName = ""
        @FocusState private var focused: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                let instances = APIKeyStore.instances(of: baseID)
                if !instances.isEmpty {
                    Text("Accounts: \(instances.map { $0.capitalized }.joined(separator: " · "))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    // Name field exists only for providers whose API can't
                    // reveal the account identity from the key (see
                    // KeySetupSpec.asksName). Otherwise "Add Account" alone;
                    // the key names itself once pasted and validated.
                    if ProviderRow.keySetupSpecs[baseID]?.asksName == true {
                        TextField("account name — optional", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .focused($focused)
                            .onSubmit(add)
                    }
                    Button("Add Account", action: add)
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
        }

        private func add() {
            let typed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased().replacingOccurrences(of: " ", with: "-")
            // Blank is fine: a placeholder is used until the pasted key
            // reveals its identity (OpenRouter label / DataForSEO login).
            let name = (typed.isEmpty || typed == "default") ? placeholderName() : typed
            APIKeyStore.addInstance(baseID, name)
            newName = ""
            store.resync()
        }

        private func placeholderName() -> String {
            let taken = APIKeyStore.instances(of: baseID)
            var n = taken.count + 2
            while taken.contains("account-\(n)") { n += 1 }
            return "account-\(n)"
        }
    }

    /// Captures the CLI's current GPT sign-in so it keeps tracking after the
    /// CLI switches to another account.
    private struct CodexAccountCaptureView: View {
        @ObservedObject var store: UsageStore
        @State private var captured: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("Multiple GPT accounts?")
                    .font(.subheadline.weight(.medium))
                Text("Capture the account Codex CLI is signed in with; SubScribe keeps tracking it after you sign the CLI into your other account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Capture Current Sign-in") {
                    if let snap = CodexAccountStore.capture() {
                        captured = snap.label
                        store.resync()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                if let captured {
                    Text("Captured \(captured)")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
    }

    private struct StoredCodexAccountView: View {
        @ObservedObject var store: UsageStore
        let providerID: String

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("Stored GPT account — tracked from its own Keychain copy; tokens renewed here, never touching the CLI's auth.json.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Remove") {
                    let accountID = String(providerID.dropFirst("codex.".count))
                    CodexAccountStore.remove(accountID)
                    store.resync()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.red)
            }
        }
    }

    static func consoleURL(_ id: String) -> URL? {
        switch id {
        case "claude": return URL(string: "https://console.anthropic.com")
        case "codex": return URL(string: "https://chatgpt.com")
        case "zai": return URL(string: "https://z.ai")
        case "openrouter": return URL(string: "https://openrouter.ai/credits")
        case "dataforseo": return URL(string: "https://dataforseo.com")
        default: return nil
        }
    }
}
