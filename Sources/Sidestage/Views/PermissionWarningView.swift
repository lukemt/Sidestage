import SwiftUI

/// The small Accessibility warning cell shown at the top of the strip. Click opens System Settings.
struct PermissionWarningView: View {
    let iconSize: Double
    let handler: StripActionHandler?

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: iconSize * 0.55))
            .foregroundStyle(.yellow)
            .frame(width: StripLayout.panelWidth(iconSize: iconSize), height: iconSize + 8)
            .contentShape(Rectangle())
            .onTapGesture { handler?.openAccessibilitySettings() }
            .help("Sidestage needs Accessibility access. Click to open System Settings.")
            .accessibilityLabel("Sidestage needs Accessibility access")
            .contextMenu {
                Button("Settings…") { handler?.openSettings() }
                Button("Quit Sidestage") { handler?.quit() }
            }
    }
}
