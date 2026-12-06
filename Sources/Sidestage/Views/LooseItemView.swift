import AppKit
import SwiftUI

/// A loose window item (rule 17): no solid tile but a pale blue, glowing wisp in the shape of
/// an icon square — a light outline, a glow and the app icon as a colourless shimmer inside.
/// It stands still: an animation here would redraw for as long as a loose window exists.
/// A click brings the app's front loose window forward.
struct LooseItemView: View {
    let model: LooseItemViewModel
    let iconSize: Double
    let handler: StripActionHandler?

    @State private var hovering = false

    private static let glow = Color(red: 0.55, green: 0.82, blue: 1.0)

    var body: some View {
        let side = StripLayout.looseTileSide(iconSize: iconSize)
        wisp(side: side)
            .frame(width: side, height: side)
            .scaleEffect(hovering ? 1.08 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .contentShape(Rectangle())
            .onTapGesture { handler?.clickLoose(itemID: model.id) }
            .onHover { hovering = $0 }
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .contextMenu {
                Button("Settings…") { handler?.openSettings() }
                Button("Quit Sidestage") { handler?.quit() }
            }
    }

    private func wisp(side: CGFloat) -> some View {
        let glow = Self.glow
        let bright = Color(red: 0.82, green: 0.94, blue: 1.0)
        let breathe = 0.5
        let lift = hovering ? 0.25 : 0.0
        let shape = RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)
        // The icon as light: its bright parts glow, its dark parts are simply not there.
        let icon = Color(red: 0.78, green: 0.93, blue: 1.0)
            .frame(width: side * 0.7, height: side * 0.7)
            .mask(
                Image(nsImage: model.icon)
                    .resizable()
                    .interpolation(.high)
                    .saturation(0)
                    .contrast(1.25)
                    .luminanceToAlpha())
        return ZStack {
            // A faint mist; also what makes the whole square clickable.
            shape.fill(
                RadialGradient(
                    colors: [glow.opacity(0.14 + 0.12 * breathe + lift), glow.opacity(0.04)],
                    center: .center, startRadius: 0, endRadius: side * 0.72))
            // The outline: bright at the top left, fading round the edge.
            shape.stroke(
                AngularGradient(
                    colors: [
                        bright.opacity(0.95), glow.opacity(0.6), glow.opacity(0.1),
                        glow.opacity(0.03), glow.opacity(0.03), glow.opacity(0.1),
                        glow.opacity(0.6), bright.opacity(0.95),
                    ],
                    center: .center, angle: .degrees(225)),
                lineWidth: 1.2
            )
            .shadow(color: glow.opacity(0.95), radius: 4 + 4 * breathe)
            icon.blur(radius: side * 0.1).opacity(0.5 + 0.3 * breathe + lift)
            icon.opacity(0.55 + 0.15 * breathe + lift)
        }
    }

    private var label: String {
        model.windowCount > 1 ? "\(model.appName) — \(model.windowCount) windows" : "\(model.appName) — window"
    }
}
