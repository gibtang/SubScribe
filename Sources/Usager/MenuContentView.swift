import SwiftUI
import AppKit
import UsagerCore

struct MenuContentView: View {
    @ObservedObject var store: UsageStore
    @State private var launchOn = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(store.providers) { provider in
                ProviderRow(provider: provider, store: store)
            }
            Divider()
            Toggle("Launch at login", isOn: launchBinding)
                .toggleStyle(.checkbox)
                .font(.caption)
            if let launchError {
                Text(launchError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Text(lastUpdatedText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh now") {
                    Task { await store.refresh() }
                }
                .buttonStyle(.borderless)
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .frame(width: 400)
        .onAppear {
            Task { await store.refreshOnOpen() }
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
                    launchError = "Launch at login unavailable: \(error.localizedDescription)"
                }
            }
        )
    }

    private var lastUpdatedText: String {
        guard let latest = store.providers.compactMap(\.lastChecked).max() else {
            return "Not checked yet"
        }
        return "Updated \(Fmt.clockTime(latest))"
    }
}

struct ProviderRow: View {
    let provider: ProviderState
    let store: UsageStore

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RingView(provider: provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.name)
                    .font(.system(size: 13, weight: .semibold))
                    .help(provider.name)
                switch provider.status {
                case .signedOut:
                    if provider.id == "zai" {
                        ZaiKeySetupView(provider: provider, store: store)
                    } else {
                        let line = "Not signed in — open \(cliHint) to log in"
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(line)
                    }
                case .failed(let message) where provider.windows.isEmpty:
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(message)
                default:
                    ForEach(provider.windows) { window in
                        let line = Fmt.windowLine(window)
                        Text(line)
                            .font(.system(size: 12))
                            .foregroundStyle(provider.status == .stale ? Color.secondary : Color.primary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(line)
                    }
                    if provider.windows.isEmpty {
                        Text("Checking…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .help("Waiting for the first usage check")
                    }
                    if provider.status == .stale {
                        let line = "stale · checked \(provider.lastChecked.map { Fmt.clockTime($0) } ?? "never")"
                        Text(line)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help(line)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var cliHint: String {
        provider.id == "claude" ? "Claude Code" : "Codex"
    }
}

/// Inline key entry for Z.ai: paste the GLM Coding Plan key, saved to Keychain.
/// Password inputs always get a show/hide toggle.
struct ZaiKeySetupView: View {
    let provider: ProviderState
    let store: UsageStore
    @State private var keyText = ""
    @State private var reveal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("GLM Coding Plan API key")
                .font(.system(size: 12, weight: .medium))
            HStack(spacing: 6) {
                Group {
                    if reveal {
                        TextField("id.secret", text: $keyText)
                    } else {
                        SecureField("id.secret", text: $keyText)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11))
                Button(reveal ? "Hide" : "Show") {
                    reveal.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Save") {
                    let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    ZaiKeyStore.save(trimmed)
                    keyText = ""
                    Task { await store.refresh(id: provider.id) }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("From z.ai → Manage API keys · stored in Keychain")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
