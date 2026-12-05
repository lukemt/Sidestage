import SwiftUI
import SidestageCore

/// The strip background, filling the root rect. Liquid Glass on macOS 26, a dark translucent
/// rounded rect for `.plain`, nothing for `.none`. While the screen is shared (rule 28) a
/// purple wash and rim lie over it, also for `.none`.
struct StripBackgroundView: View {
    let style: StripBackground
    var shared = false

    /// The colour of rule 28, close to the one of macOS's own screen-sharing indicator.
    static let sharedColor = Color(red: 0.62, green: 0.32, blue: 0.95)

    var body: some View {
        let radius = StripLayout.backgroundCornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            switch style {
            case .glass:
                Color.clear.glassEffect(.regular, in: .rect(cornerRadius: radius))
            case .plain:
                RoundedRectangle(cornerRadius: radius).fill(Color.black.opacity(0.45))
            case .none:
                Color.clear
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
