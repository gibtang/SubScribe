import SwiftUI
import SubScribeCore

/// Concentric rings around the provider logo: inner = Session Window, outer = Weekly Window.
/// Trim-based so fills spring-animate; Canvas is only used for the fallback glyph.
struct RingView: View {
    let provider: ProviderState
    static let side: CGFloat = 64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let credits = provider.credits {
                // Credit providers: one ring over the grant, if a total exists.
                creditRing(credits, diameter: 58)
            } else {
                ring(provider.windows.first { $0.kind == .session }, diameter: 40)
                ring(provider.windows.first { $0.kind == .weekly }, diameter: 58)
            }
            badge
        }
        .frame(width: Self.side, height: Self.side)
    }

    private func creditRing(_ credits: CreditBalance, diameter: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.12), lineWidth: 5)
            if let utilization = credits.utilization {
                Circle()
                    .trim(from: 0, to: min(max(utilization / 100, 0), 1))
                    .stroke(
                        StatusIconRenderer.color(for: utilization),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85),
                        value: utilization
                    )
            }
        }
        .frame(width: diameter, height: diameter)
    }

    /// A missing window is skipped silently (no track, no fill).
    private func ring(_ snapshot: WindowSnapshot?, diameter: CGFloat) -> some View {
        ZStack {
            if let snapshot {
                Circle()
                    .stroke(Color.primary.opacity(0.12), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: min(max(snapshot.utilization / 100, 0), 1))
                    .stroke(
                        StatusIconRenderer.color(for: snapshot.utilization),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85),
                        value: snapshot.utilization
                    )
            }
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder private var badge: some View {
        if let logo = ProviderLogoImage.image(for: provider.id) {
            Circle()
                .fill(provider.badgeColor)
                .frame(width: 32, height: 32)
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .frame(width: 17, height: 17)
        } else {
            // No official glyph: generic white badge with the provider's
            // initial (dark, so it reads on white in light and dark mode).
            ZStack {
                Circle()
                    .fill(provider.badgeColor)
                    .frame(width: 32, height: 32)
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    context.draw(
                        Text(String(provider.name.prefix(1)))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(provider.letterColor),
                        at: center
                    )
                }
                .frame(width: 32, height: 32)
            }
        }
    }
}

/// Official brand glyphs, bundled as SVG with their own colors baked in.
/// Providers without one get no image (generic badge) — never another
/// company's mark.
enum ProviderLogoImage {
    private static var cache: [String: NSImage] = [:]

    static func image(for providerID: String) -> NSImage? {
        let base = String(providerID.split(separator: ".").first ?? Substring(providerID))
        let name: String?
        switch base {
        case "claude": name = "claude"
        case "zai": name = "zai"
        case "codex": name = "openai"
        default: name = nil
        }
        guard let name, let cached = load(name) else { return nil }
        return cached
    }

    private static func load(_ name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        guard let url = Bundle.module.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url)
        else { return nil }
        Self.cache[name] = image
        return image
    }
}

extension ProviderState {
    /// Anthropic clay #D97757 / Z.ai white badge / OpenAI dark-icon
    /// near-black #161616 / everyone else generic white.
    var badgeColor: Color {
        switch String(id.split(separator: ".").first ?? Substring(id)) {
        case "claude":
            return Color(red: 0.851, green: 0.467, blue: 0.341)
        case "zai":
            return .white
        case "codex":
            return Color(red: 0.086, green: 0.086, blue: 0.086)
        default:
            return .white
        }
    }

    /// Initial color for the generic badge: dark on white, white on dark.
    var letterColor: Color {
        badgeColor == .white ? .primary : .white
    }
}

enum ProviderLogo {
    case claude
    case codex

    static func forID(_ id: String) -> ProviderLogo {
        id == "claude" ? .claude : .codex
    }

    func draw(in context: GraphicsContext, center: CGPoint, size: CGFloat, color: Color) {
        switch self {
        case .claude:
            // Starburst asterisk.
            var path = Path()
            let spokes = 8
            for i in 0..<spokes {
                let angle = Double(i) * 2 * Double.pi / Double(spokes) - Double.pi / 2
                let innerX = center.x + cos(angle) * size * 0.20
                let innerY = center.y + sin(angle) * size * 0.20
                let outerX = center.x + cos(angle) * size * 0.5
                let outerY = center.y + sin(angle) * size * 0.5
                path.move(to: CGPoint(x: innerX, y: innerY))
                path.addLine(to: CGPoint(x: outerX, y: outerY))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: max(1.5, size * 0.10), lineCap: .round))
        case .codex:
            // Hexagonal knot approximation: two interlocked hexagons.
            for (radius, rotation) in [(size * 0.5, 0.0), (size * 0.30, Double.pi / 6)] {
                context.stroke(
                    Self.hexagon(center: center, radius: radius, rotation: rotation),
                    with: .color(color),
                    style: StrokeStyle(lineWidth: max(1.2, size * 0.08), lineCap: .round)
                )
            }
        }
    }

    private static func hexagon(center: CGPoint, radius: CGFloat, rotation: Double) -> Path {
        var path = Path()
        for i in 0...6 {
            let angle = Double(i) / 6 * 2 * Double.pi + rotation
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
