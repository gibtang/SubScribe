import SwiftUI
import AppKit
import SubScribeCore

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
    /// Continuous gradient: systemGreen (barely used) → systemYellow (half) →
    /// systemRed (all used). Anchors resolve at draw time so they adapt to
    /// light/dark appearance. Feeds ring arcs and the menu bar icon in lockstep.
    static func color(for utilization: Double) -> Color {
        let u = min(max(utilization, 0), 100) / 100
        func anchor(_ color: NSColor) -> SIMD3<Float> {
            guard let srgb = color.usingColorSpace(.sRGB) else { return SIMD3(0, 1, 0) }
            return SIMD3<Float>(Float(srgb.redComponent), Float(srgb.greenComponent), Float(srgb.blueComponent))
        }
        let green = anchor(.systemGreen)
        let yellow = anchor(.systemYellow)
        let red = anchor(.systemRed)
        let from: SIMD3<Float>, to: SIMD3<Float>, t: Float
        if u <= 0.5 {
            (from, to, t) = (green, yellow, Float(u * 2))
        } else {
            (from, to, t) = (yellow, red, Float((u - 0.5) * 2))
        }
        let mixed = from + (to - from) * t
        return Color(red: Double(mixed.x), green: Double(mixed.y), blue: Double(mixed.z))
    }

    /// Battery-app behavior: template-monochrome (adapts to the menu bar's
    /// appearance) normally; color appears only at warning levels (>=60% used).
    @MainActor
    static func image(worst: Double?) -> NSImage? {
        let warn = (worst ?? 0) >= 60
        let tint: Color = warn ? color(for: worst ?? 100) : .black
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
        image?.isTemplate = !warn
        return image
    }
}
