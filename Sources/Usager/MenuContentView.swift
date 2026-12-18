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
                ProviderRow(provider: provider)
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

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RingView(provider: provider)
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.name)
                    .font(.system(size: 13, weight: .semibold))
                switch provider.status {
                case .signedOut:
                    Text("Not signed in — open \(cliHint) to log in")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                case .failed(let message) where provider.windows.isEmpty:
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                default:
                    ForEach(provider.windows) { window in
                        Text(Fmt.windowLine(window))
                            .font(.system(size: 12))
                            .foregroundStyle(provider.status == .stale ? Color.secondary : Color.primary)
                    }
                    if provider.windows.isEmpty {
                        Text("Checking…")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if provider.status == .stale {
                        Text("stale · checked \(provider.lastChecked.map { Fmt.clockTime($0) } ?? "never")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
