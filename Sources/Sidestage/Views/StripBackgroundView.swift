import SwiftUI
import SidestageCore

/// The background of one section of the strip (rule 10a), filling the rect the layout gives it.
/// Liquid Glass on macOS 26, a dark translucent rounded rect for `.plain`, nothing for `.none`.
/// The section of the Space being shown (`active`) is tinted in the accent colour. While the
/// screen is shared (rule 28) a purple wash and rim lie over it. Both are drawn for `.none` too.
struct StripBackgroundView: View {
    let style: StripBackground
    var shared = false
    var active = false

    /// The colour of rule 28, close to the one of macOS's own screen-sharing indicator.
    static let sharedColor = Color(red: 0.62, green: 0.32, blue: 0.95)
    /// Rule 10a: the tint of the active section.
    static let activeTint = Color.accentColor.opacity(0.35)

    var body: some View {
        let radius = StripLayout.backgroundCornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            switch style {
            case .glass:
                // The glass is drawn on a clear colour, which takes no clicks: without a hit
                // layer a right click between the items fell through to the window behind.
                shape.fill(Color.black.opacity(0.001))
                Color.clear.glassEffect(
                    active ? .regular.tint(Self.activeTint) : .regular, in: .rect(cornerRadius: radius))
            case .plain:
                RoundedRectangle(cornerRadius: radius).fill(Color.black.opacity(0.45))
            case .none:
                Color.clear
            }
            if active && style != .glass {
                // With no background the strip stays click-through.
                shape.fill(Self.activeTint)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if shared {
                shape.fill(Self.sharedColor.opacity(0.42))
                    .overlay(shape.strokeBorder(Self.sharedColor.opacity(0.95), lineWidth: 1.5))
                    .shadow(color: Self.sharedColor.opacity(0.7), radius: 5)
                    .transition(.opacity)
            }
        }
    }
}
