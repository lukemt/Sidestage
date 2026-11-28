import SwiftUI
import SidestageCore

/// The strip background, filling the root rect. Liquid Glass on macOS 26, a dark translucent
/// rounded rect for `.plain`, nothing for `.none`.
struct StripBackgroundView: View {
    let style: StripBackground

    var body: some View {
        let radius = StripLayout.backgroundCornerRadius
        switch style {
        case .glass:
            Color.clear.glassEffect(.regular, in: .rect(cornerRadius: radius))
        case .plain:
            RoundedRectangle(cornerRadius: radius).fill(Color.black.opacity(0.45))
        case .none:
            Color.clear
        }
    }
}
