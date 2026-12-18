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
    /// Continuous gradient: green (barely used) → yellow (half) → red (all used).
    /// Feeds the ring arcs and the menu bar icon so both shift in lockstep.
    static func color(for utilization: Double) -> Color {
        let u = min(max(utilization, 0), 100) / 100
        // Apple Watch ring anchors: lime #92E82A, vivid yellow #FFE500, hot red #FF4B55.
        let green = SIMD3<Float>(0.573, 0.910, 0.165)
        let yellow = SIMD3<Float>(1.0, 0.898, 0.0)
        let red = SIMD3<Float>(1.0, 0.294, 0.333)
        let from: SIMD3<Float>, to: SIMD3<Float>, t: Float
        if u <= 0.5 {
            (from, to, t) = (green, yellow, Float(u * 2))
        } else {
            (from, to, t) = (yellow, red, Float((u - 0.5) * 2))
        }
        let mixed = from + (to - from) * t
        return Color(red: Double(mixed.x), green: Double(mixed.y), blue: Double(mixed.z))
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
