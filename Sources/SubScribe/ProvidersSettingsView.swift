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
                    store.setEnabled(provider.id, on)
                    // On + nothing to read: open the row so the next thing
                    // seen is how to sign in, not a spinner that errors.
                    if on, provider.windows.isEmpty, provider.credits == nil, provider.status != .ok {
                        onToggle()
                    }
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .help("Show in the menu bar dropdown")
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
            if let spec = ProviderRow.keySetupSpecs[provider.id] {
                KeySetupView(provider: provider, store: store, spec: spec)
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
