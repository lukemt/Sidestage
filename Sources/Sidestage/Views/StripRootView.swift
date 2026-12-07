import SidestageCore
import SwiftUI

/// One row of the strip column: an item or a section gap.
enum StripRow: Identifiable, Equatable {
    case item(StripItemViewModel)
    /// A section gap with its own stable id.
    case gap(String)

    var id: String {
        switch self {
        case .item(let item): item.id
        case .gap(let id): id
        }
    }

    /// Live section, gap, desktop groups (a gap before each further group; rules 9, 10a, 20).
    /// One flat list, so an item that changes section keeps its identity and slides to its new
    /// place instead of fading out and in.
    static func rows(live: [StripItemViewModel], items: [StripItemViewModel]) -> [StripRow] {
        var rows: [StripRow] = live.map { .item($0) }
        if !live.isEmpty && !items.isEmpty { rows.append(.gap("gap.live")) }
        for item in items {
            if item.startsGroup { rows.append(.gap("gap." + item.id)) }
            rows.append(.item(item))
        }
        return rows
    }
}

/// The strip: optional Accessibility warning, live section, then one group per desktop, with a
/// gap between sections.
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
        rows.map(\.id)
            + state.loose.map(\.id)
            + (state.showsPermissionWarning ? ["sidestage.warning"] : [])
            + ["loose.top:\(state.looseAtTop)", "edge:\(state.edge.rawValue)"]
            + ["gap:\(state.sectionSpacing):\(state.showsSectionDivider):\(state.itemSpacing)"]
            // Rule 9a: an item turning small or back moves its neighbours.
            + state.items.filter(\.isSmall).map { "small:" + $0.id }
    }

    /// Ids of the active items: changes here animate the highlight.
    private var activeKey: [String] {
        (state.live + state.items).filter { $0.isActive }.map(\.id)
    }

    private var rows: [StripRow] {
        StripRow.rows(live: state.live, items: state.items)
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
                    .frame(along: 1, across: state.iconSize * 0.6, vertical: state.edge.isVertical)
            }
        }
        // The gap is extra distance on top of the normal item spacing. This view adds one more
        // column spacing by being there, so its own extent is the gap minus that.
        .frame(
            along: max(
                state.sectionSpacing - StripLayout.cellSpacing(iconGap: state.itemSpacing),
                showsLine ? 1 : 0),
            vertical: state.edge.isVertical)
        .accessibilityHidden(true)
    }

    /// The loose items keep the section gap from the strip.
    private var looseDistance: CGFloat {
        max(CGFloat(state.sectionSpacing), StripLayout.looseMinGap)
    }

    @ViewBuilder private var looseColumn: some View {
        if !state.loose.isEmpty {
            let spacing = max(CGFloat(state.itemSpacing), StripLayout.looseMinGap)
            let stack = state.edge.isVertical
                ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
            stack {
                ForEach(state.loose) { item in
                    LooseItemView(model: item, iconSize: state.iconSize, handler: state.handler)
                        .transition(itemTransition)
                }
            }
        }
    }

    @ViewBuilder private var stripMenu: some View {
        if state.isScreenShared {
            AnnouncementsWhileSharedToggle(allowed: state.announcementsAllowedWhileShared, handler: state.handler)
            Divider()
        }
        Button("Settings…") { state.handler?.openSettings() }
        Button("Quit Sidestage") { state.handler?.quit() }
    }

    var body: some View {
        ZStack(alignment: state.edge.alignment) {
            if state.isCollapsed {
                // Hidden: only the tab stays, at the screen edge, to bring the strip back. On
                // a full-screen Space not even that (rule 13a).
                if state.showsEdgeTab {
                    HideHandleView(
                        mode: .tab, edge: state.edge, iconSize: state.iconSize, shared: state.isScreenShared
                    ) {
                        state.handler?.toggleHidden()
                    }
                    .opacity(state.isEmpty ? 0 : 1)
                    .contextMenu { stripMenu }
                    .transition(.opacity)
                }
            } else {
                strip
                    .transition(.move(edge: state.edge.moveEdge).combined(with: .opacity))
            }
        }
        // The outermost flexible frame makes the named space coincide with the hosting view
        // bounds, even when the panel is temporarily taller than the content.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: state.edge.alignment)
        .coordinateSpace(.named(StripLayout.coordinateSpaceName))
        // Rule 11a: the copy of a dragged item, in the same coordinates as the item frames.
        .overlay(alignment: .topLeading) { DragOverlayView(state: state) }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: layoutKey)
        // Also moves the neighbours of the active item when it needs room for its highlight.
        .animation(.easeInOut(duration: 0.22), value: activeKey)
        .animation(.easeOut(duration: 0.2), value: state.isCollapsed)
        .animation(.easeInOut(duration: 0.3), value: state.isScreenShared)
    }

    private var strip: some View {
        let iconSize = state.iconSize
        let vertical = state.edge.isVertical
        let thickness = StripLayout.panelWidth(iconSize: iconSize)
        // Like a VStack (an HStack at the top or bottom edge), but small items (rule 9a) share
        // a line two at a time.
        return StripColumnLayout(
            spacing: StripLayout.cellSpacing(iconGap: state.itemSpacing), vertical: vertical
        ) {
            if state.showsPermissionWarning {
                PermissionWarningView(iconSize: iconSize, handler: state.handler, vertical: vertical)
                    .transition(itemTransition)
            }
            ForEach(rows) { row in
                switch row {
                case .gap:
                    sectionGap
                case .item(let item):
                    StripItemView(
                        model: item, iconSize: iconSize, handler: state.handler,
                        edge: state.edge, iconGap: state.itemSpacing,
                        otherSpaceOpacity: state.otherSpaceOpacity,
                        showsSpaceNumber: state.showsSpaceNumbers,
                        onFrameChange: { [state] id, frame in state.itemFrames[id] = frame },
                        announcementsWhileShared: state.isScreenShared ? state.announcementsAllowedWhileShared : nil,
                        isDragged: state.draggedID == item.id, dragActive: state.draggedID != nil)
                        .layoutValue(key: SmallCell.self, value: item.isSmall)
                        .layoutValue(key: SmallRunStart.self, value: item.startsGroup)
                        .transition(itemTransition)
                }
            }
            // The last row: a small handle that hides the strip, or keeps one that is only
            // out at the edge.
            HideHandleView(mode: state.isPeeking ? .keep : .hide, edge: state.edge, iconSize: iconSize) {
                state.handler?.toggleHidden()
            }
        }
        .padding(vertical ? .vertical : .horizontal, StripLayout.contentPadding)
        .frame(across: thickness, vertical: vertical)
        .background(StripBackgroundView(style: state.background, shared: state.isScreenShared))
        // The glass is drawn on a clear colour, which takes no clicks: without a hit layer a
        // right click between the items fell through to the window behind. With no background
        // the strip stays click-through there.
        .background {
            if state.background != .none {
                RoundedRectangle(cornerRadius: StripLayout.backgroundCornerRadius)
                    .fill(Color.black.opacity(0.001))
            }
        }
        // Nothing to show (no window anywhere): no empty pill either.
        .opacity(state.stripIsEmpty ? 0 : 1)
        .contextMenu { stripMenu }
        // The loose windows hang before or after the strip (above or below a column, left or
        // right of a row) as an overlay, so the strip itself stays centred where it is.
        .overlay(
            alignment: vertical
                ? (state.looseAtTop ? .top : .bottom) : (state.looseAtTop ? .leading : .trailing)
        ) {
            looseColumn
                .alignmentGuide(.top) { $0.height + looseDistance }
                .alignmentGuide(.bottom) { _ in -looseDistance }
                .alignmentGuide(.leading) { $0.width + looseDistance }
                .alignmentGuide(.trailing) { _ in -looseDistance }
        }
    }
}

/// Rule 11a: the dragged item's copy, following the pointer above the strip. The only view that
/// reads the pointer position, so a pointer move redraws this and nothing else.
struct DragOverlayView: View {
    let state: StripViewState

    var body: some View {
        if let id = state.draggedID, let item = state.items.first(where: { $0.id == id }) {
            let origin = state.dragOrigin
            let vertical = state.edge.isVertical
            let thickness = StripLayout.panelWidth(iconSize: state.iconSize)
            // Across the strip it stays inside it, where the panel ends.
            let x = vertical
                ? min(max(origin.minX + state.dragTranslation.width, 0), max(thickness - origin.width, 0))
                : origin.minX + state.dragTranslation.width
            let y = vertical
                ? origin.minY + state.dragTranslation.height
                : min(max(origin.minY + state.dragTranslation.height, 0), max(thickness - origin.height, 0))
            StripItemView(
                model: item, iconSize: state.iconSize, handler: nil, iconGap: state.itemSpacing,
                otherSpaceOpacity: state.otherSpaceOpacity, showsSpaceNumber: state.showsSpaceNumbers,
                dragActive: true)
                .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                .scaleEffect(1.06)
                .frame(width: origin.width, height: origin.height)
                .position(x: x + origin.width / 2, y: y + origin.height / 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                // It follows the pointer exactly, also in the moment the items below reorder.
                .transaction { $0.animation = nil }
        }
    }
}

/// The handle that hides the strip (its last row: a small grey chevron, no tile), keeps a strip
/// that is out at the edge (the same row, the chevron pointing inward) or brings a hidden one
/// back (alone at the screen edge: a small glass tab with a chevron, visible on any wallpaper).
struct HideHandleView: View {
    enum Mode {
        case hide
        case keep
        case tab
    }

    let mode: Mode
    /// The strip's screen edge: where the chevron points.
    var edge: StripEdge = .left
    let iconSize: Double
    /// Rule 28: tints the collapsed tab while the screen is shared.
    var shared = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if mode == .tab { tab } else { chevron }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityElement()
        .accessibilityLabel(mode == .hide ? "Hide Sidestage" : "Show Sidestage")
        .accessibilityAddTraits(.isButton)
    }

    private var help: String {
        switch mode {
        case .hide: "Hide Sidestage here"
        case .keep: "Keep Sidestage shown here"
        case .tab: "Show Sidestage here"
        }
    }

    /// The whole row is the click target (icon wide, about half an icon high); on hover a
    /// rounded highlight appears behind the chevron and the chevron nudges the way it points:
    /// toward the edge to hide, inward to keep.
    private var chevron: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let nudge: CGFloat = mode == .keep ? -3 : 3
        return Image(systemName: edge.chevron(outward: mode == .hide))
            .font(.system(size: max(12, iconSize * 0.28), weight: .bold))
            .foregroundStyle(Color.primary.opacity(hovering ? 0.9 : 0.45))
            .offset(
                x: hovering ? edge.outward.width * nudge : 0, y: hovering ? edge.outward.height * nudge : 0)
            .frame(along: max(26, iconSize * 0.56), across: iconSize, vertical: edge.isVertical)
            .background(shape.fill(Color.primary.opacity(hovering ? 0.14 : 0)))
            .overlay(shape.strokeBorder(Color.primary.opacity(hovering ? 0.18 : 0), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var tab: some View {
        let shape = Capsule(style: .continuous)
        return Image(systemName: edge.chevron(outward: false))
            .font(.system(size: max(10, iconSize * 0.22), weight: .bold))
            .foregroundStyle(Color.primary.opacity(hovering ? 0.9 : 0.6))
            .frame(along: max(44, iconSize * 1.1), across: max(16, iconSize * 0.34), vertical: edge.isVertical)
            .background(shape.fill(.regularMaterial))
            .overlay(shape.fill(StripBackgroundView.sharedColor.opacity(shared ? 0.45 : 0)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .scaleEffect(hovering ? 1.08 : 1, anchor: edge.unitPoint)
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// Rule 28a: the context-menu toggle that shows announcements for the rest of this screen
/// share. Offered only while the screen is shared; it turns itself off when the share ends.
struct AnnouncementsWhileSharedToggle: View {
    let allowed: Bool
    let handler: StripActionHandler?

    var body: some View {
        Toggle(
            "Show Announcements While Sharing",
            isOn: Binding(get: { allowed }, set: { _ in handler?.toggleAnnouncementsWhileShared() }))
    }
}
