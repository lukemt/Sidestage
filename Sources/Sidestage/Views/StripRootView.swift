import SwiftUI

/// The strip: optional Accessibility warning, pinned items (one group per Space), recent items,
/// with a gap between sections.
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
            + state.pinned.filter(\.startsGroup).map { "gap." + $0.id }
            + state.loose.map(\.id)
            + (state.showsPermissionWarning ? ["sidestage.warning"] : [])
            + ["loose.top:\(state.looseAtTop)"]
            + ["gap:\(state.sectionSpacing):\(state.showsSectionDivider):\(state.itemSpacing)"]
    }

    /// Ids of the active items: changes here animate the highlight.
    private var activeKey: [String] {
        (state.pinned + state.recent).filter { $0.isActive }.map(\.id)
    }

    /// The gap between two sections, with the optional thin line centred in it.
    @ViewBuilder private var sectionGap: some View {
        let showsLine = state.showsSectionDivider
        // A gap of 0 without a line is no view at all: the sections then sit like one list.
        if state.sectionSpacing > 0 || showsLine {
            sectionGapBody(showsLine: showsLine)
        }
    }

    private func sectionGapBody(showsLine: Bool) -> some View {
        ZStack {
            if showsLine {
                Rectangle()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: state.iconSize * 0.6, height: 1)
            }
        }
        // The gap is extra distance on top of the normal item spacing. This view adds one more
        // column spacing by being there, so its own height is the gap minus that.
        .frame(
            height: max(
                state.sectionSpacing - StripLayout.cellSpacing(iconGap: state.itemSpacing),
                showsLine ? 1 : 0))
        .accessibilityHidden(true)
    }

    /// The loose items keep the section gap from the strip.
    private var looseDistance: CGFloat {
        max(CGFloat(state.sectionSpacing), StripLayout.looseMinGap)
    }

    @ViewBuilder private var looseColumn: some View {
        if !state.loose.isEmpty {
            VStack(spacing: max(CGFloat(state.itemSpacing), StripLayout.looseMinGap)) {
                ForEach(state.loose) { item in
                    LooseItemView(model: item, iconSize: state.iconSize, handler: state.handler)
                        .transition(itemTransition)
                }
            }
        }
    }

    var body: some View {
        let iconSize = state.iconSize
        VStack(spacing: StripLayout.cellSpacing(iconGap: state.itemSpacing)) {
            if state.showsPermissionWarning {
                PermissionWarningView(iconSize: iconSize, handler: state.handler)
                    .transition(itemTransition)
            }
            ForEach(state.pinned) { item in
                if item.startsGroup {
                    sectionGap.id("gap." + item.id)
                }
                StripItemView(
                    model: item, iconSize: iconSize, handler: state.handler,
                    iconGap: state.itemSpacing,
                    otherSpaceOpacity: state.otherSpaceOpacity,
                    showsSpaceNumber: state.showsSpaceNumbers)
                    .transition(itemTransition)
            }
            if !state.pinned.isEmpty && !state.recent.isEmpty {
                sectionGap
            }
            ForEach(state.recent) { item in
                StripItemView(
                    model: item, iconSize: iconSize, handler: state.handler,
                    iconGap: state.itemSpacing,
                    otherSpaceOpacity: state.otherSpaceOpacity,
                    showsSpaceNumber: state.showsSpaceNumbers)
                    .transition(itemTransition)
            }
        }
        .padding(.vertical, StripLayout.contentPadding)
        .frame(width: StripLayout.panelWidth(iconSize: iconSize))
        .background(StripBackgroundView(style: state.background))
        // Nothing to show (an empty Space with other Spaces hidden): no empty pill either.
        .opacity(state.stripIsEmpty ? 0 : 1)
        .contextMenu {
            Button("Settings…") { state.handler?.openSettings() }
            Button("Quit Sidestage") { state.handler?.quit() }
        }
        // The loose windows hang above or below the strip as an overlay, so the strip itself
        // stays centred where it is.
        .overlay(alignment: state.looseAtTop ? .top : .bottom) {
            looseColumn
                .alignmentGuide(.top) { $0.height + looseDistance }
                .alignmentGuide(.bottom) { _ in -looseDistance }
        }
        // The outermost flexible frame makes the named space coincide with the hosting view
        // bounds, even when the panel is temporarily taller than the content.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(StripLayout.coordinateSpaceName))
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: layoutKey)
        // Also moves the neighbours of the active item when it needs room for its highlight.
        .animation(.easeInOut(duration: 0.22), value: activeKey)
    }
}
