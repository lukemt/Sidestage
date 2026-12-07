import SwiftUI

/// The small Accessibility warning cell shown at the start of the strip. Click opens System Settings.
struct PermissionWarningView: View {
    let iconSize: Double
    let handler: StripActionHandler?
    var vertical = true

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: iconSize * 0.55))
            .foregroundStyle(.yellow)
            .frame(along: iconSize + 8, across: StripLayout.panelWidth(iconSize: iconSize), vertical: vertical)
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
