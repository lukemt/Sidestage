import SwiftUI

/// The strip: optional Accessibility warning, pinned items, a short divider, recent items.
/// Sized by its ideal height; the panel controller reads `fittingSize`.
struct StripRootView: View {
    let state: StripViewState

    init(state: StripViewState) {
        self.state = state
    }

    private var itemTransition: AnyTransition {
        .scale(scale: 0.6).combined(with: .opacity)
    }

    /// Ids of everything in the strip, plus a marker for the warning: changes here animate the layout.
    private var layoutKey: [String] {
        state.pinned.map(\.id)
            + state.recent.map(\.id)
            + (state.showsPermissionWarning ? ["sidestage.warning"] : [])
    }

    /// Ids of the active items: changes here animate the highlight.
    private var activeKey: [String] {
        (state.pinned + state.recent).filter { $0.isActive }.map(\.id)
    }

    var body: some View {
        let iconSize = state.iconSize
        VStack(spacing: 2) {
            if state.showsPermissionWarning {
                PermissionWarningView(iconSize: iconSize, handler: state.handler)
                    .transition(itemTransition)
            }
            ForEach(state.pinned) { item in
                StripItemView(model: item, iconSize: iconSize, handler: state.handler)
                    .transition(itemTransition)
            }
            if !state.pinned.isEmpty && !state.recent.isEmpty {
                Rectangle()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: iconSize * 0.6, height: 1)
                    .padding(.vertical, 3)
            }
            ForEach(state.recent) { item in
                StripItemView(model: item, iconSize: iconSize, handler: state.handler)
                    .transition(itemTransition)
            }
        }
        .padding(.vertical, StripLayout.contentPadding)
        .frame(width: StripLayout.panelWidth(iconSize: iconSize))
        .background(StripBackgroundView(style: state.background))
        .contextMenu {
            Button("Settings…") { state.handler?.openSettings() }
            Button("Quit Sidestage") { state.handler?.quit() }
        }
        // The outermost flexible frame makes the named space coincide with the hosting view
        // bounds, even when the panel is temporarily taller than the content.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(StripLayout.coordinateSpaceName))
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: layoutKey)
        .animation(.easeInOut(duration: 0.2), value: activeKey)
    }
}
