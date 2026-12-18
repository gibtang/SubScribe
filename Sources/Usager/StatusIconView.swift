import SwiftUI
import AppKit
import UsagerCore

/// The idle menu bar label: gauge icon + tightest window %, color-coded.
struct StatusIconView: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        if let image = StatusIconRenderer.image(worst: store.worstUtilization) {
            Image(nsImage: image)
                .renderingMode(.original)
        } else {
            Image(systemName: "gauge.with.needle")
        }
    }
}

enum StatusIconRenderer {
    /// Amber at 60% used, red at 85%.
    static func color(for utilization: Double) -> Color {
        if utilization >= 85 { return .red }
        if utilization >= 60 { return .orange }
        return .green
    }

    @MainActor
    static func image(worst: Double?) -> NSImage? {
        let tint: Color = worst.map { color(for: $0) } ?? .secondary
        let view = HStack(spacing: 3) {
            Image(systemName: "gauge.with.needle")
                .font(.system(size: 13, weight: .medium))
            if let worst {
                Text("\(Int(worst.rounded()))%")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(tint)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}
