import SwiftUI
import SubScribeCore

/// Shown when the 30-day trial has ended and no License is active.
/// Password inputs always get a show/hide toggle.
struct UnlockView: View {
    @ObservedObject var licensing: LicensingService
    @State private var keyText = ""
    @State private var reveal = false
    @State private var isActivating = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your 30-day trial has ended")
                    .font(.title3.weight(.semibold))
                Text("SubScribe keeps watching your Claude, Codex and Z.ai limits. A one-time license unlocks it forever on up to 5 Macs.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                NSWorkspace.shared.open(LicensingService.checkoutURL)
            } label: {
                Text("Buy a Lifetime License")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            Text("Secure payment via Lemon Squeezy · 30-day money-back guarantee")
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            Text("Already bought? Enter your license key")
                .font(.subheadline.weight(.medium))
            HStack(spacing: 6) {
                Group {
                    if reveal {
                        TextField("xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", text: $keyText)
                    } else {
                        SecureField("xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx", text: $keyText)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.subheadline)
                Button(reveal ? "Hide" : "Show") {
                    reveal.toggle()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button(isActivating ? "Activating…" : "Activate") {
                    let trimmed = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, !isActivating else { return }
                    isActivating = true
                    Task {
                        await licensing.activate(key: trimmed)
                        isActivating = false
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isActivating)
            }
            if let error = licensing.activationError {
                Text("Couldn't activate: \(error)")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}
