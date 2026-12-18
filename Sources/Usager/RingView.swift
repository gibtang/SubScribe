import SwiftUI
import UsagerCore

/// Concentric rings around the provider logo: inner = Session Window, outer = Weekly Window.
struct RingView: View {
    let provider: ProviderState
    static let side: CGFloat = 64

    var body: some View {
        ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)

                func ring(_ snapshot: WindowSnapshot?, radius: CGFloat, width: CGFloat) {
                // A missing window is skipped silently (no track, no fill).
                guard let snapshot else { return }
                let track = Path(ellipseIn: CGRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                    let tint = StatusIconRenderer.color(for: snapshot.utilization)
                    if snapshot.utilization >= 100 {
                        context.stroke(track, with: .color(tint), lineWidth: width)
                    } else {
                        context.stroke(track, with: .color(Color.primary.opacity(0.14)), lineWidth: width)
                        var arc = Path()
                        arc.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(-90),
                            endAngle: .degrees(-90 + 360 * snapshot.utilization / 100),
                            clockwise: false
                        )
                        context.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: width, lineCap: .round))
                    }
                }

                ring(provider.windows.first { $0.kind == .weekly }, radius: size.width / 2 - 3, width: 5)
                ring(provider.windows.first { $0.kind == .session }, radius: size.width / 2 - 12, width: 5)

                // Brand badge: clay disc (Anthropic) / near-black disc (OpenAI dark icon).
                let badgeRadius: CGFloat = 16
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: center.x - badgeRadius,
                        y: center.y - badgeRadius,
                        width: badgeRadius * 2,
                        height: badgeRadius * 2
                    )),
                    with: .color(provider.badgeColor)
                )
            }
            if provider.id == "zai" {
                Text("Z")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            } else if let logo = ProviderLogoImage.image(for: provider.id) {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 17, height: 17)
            } else {
                Canvas { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    ProviderLogo.forID(provider.id).draw(in: context, center: center, size: 24, color: .primary)
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
    }
}

/// Official brand glyphs (Simple Icons), bundled as SVG and tinted via template mode.
enum ProviderLogoImage {
    private static var cache: [String: NSImage] = [:]

    static func image(for providerID: String) -> NSImage? {
        let name = providerID == "claude" ? "claude" : "openai"
        if let cached = cache[name] { return cached }
        guard let url = Bundle.module.url(forResource: name, withExtension: "svg"),
              let image = NSImage(contentsOf: url)
        else { return nil }
        // Glyphs carry their own brand color (cream on clay / white on black).
        cache[name] = image
        return image
    }
}

extension ProviderState {
    /// Anthropic clay #D97757 / Zhipu blue / OpenAI dark-icon near-black #161616.
    var badgeColor: Color {
        switch id {
        case "claude":
            return Color(red: 0.851, green: 0.467, blue: 0.341)
        case "zai":
            return Color(red: 0.16, green: 0.45, blue: 0.94)
        default:
            return Color(red: 0.086, green: 0.086, blue: 0.086)
        }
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
