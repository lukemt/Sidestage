import SidestageCore
import SwiftUI

/// One row of the strip column: an item in its section.
struct StripRow: Identifiable, Equatable {
    let item: StripItemViewModel
    /// Rule 10a: a `StripSection` id.
    let section: String

    var id: String { item.id }

    /// Live section, then the groups (rules 9, 10a, 20). One flat list, so an item that changes
    /// section keeps its identity and slides to its new place instead of fading out and in.
    static func rows(live: [StripItemViewModel], items: [StripItemViewModel]) -> [StripRow] {
        live.map { StripRow(item: $0, section: StripSection.live) }
            + items.map { StripRow(item: $0, section: $0.section) }
    }
}

/// The strip: optional Accessibility warning, live section, the groups and the hide handle, each
/// a section on a background of its own (rule 10a).
/// Sized by its ideal height; the panel controller reads `fittingSize`.
struct StripRootView: View {
    let state: StripViewState

    init(state: StripViewState) {
        self.state = state
    }

    private var itemTransition: AnyTransition {
        .scale(scale: 0.6).combined(with: .opacity)
    }

    /// Ids of everything in the strip with its section, plus a marker for the warning: changes
    /// here animate the layout.
    private var layoutKey: [String] {
        rows.map { $0.section + "/" + $0.id }
            + state.loose.map(\.id)
            + (state.showsPermissionWarning ? ["sidestage.warning"] : [])
            + ["loose.top:\(state.looseAtTop)", "edge:\(state.edge.rawValue)"]
            + ["gap:\(state.itemSpacing)"]
            // Rule 9a: an item turning small or back moves its neighbours.
            + state.items.filter(\.isSmall).map { "small:" + $0.id }
    }

    /// Ids of the active items and of the section of the Space being shown: changes here
    /// animate the highlight and the tint.
    private var activeKey: [String] {
        (state.live + state.items).filter { $0.isActive }.map(\.id) + [state.currentSection ?? ""]
    }

    private var rows: [StripRow] {
        StripRow.rows(live: state.live, items: state.items)
    }

    /// Rule 10a: the sections in the order they stand, each once.
    private var sections: [String] {
        var ids = state.showsPermissionWarning ? [StripSection.warning] : []
        for row in rows where ids.last != row.section { ids.append(row.section) }
        return ids + [StripSection.handle]
    }

    /// The loose items keep the section gap from the strip.
    private var looseDistance: CGFloat { StripLayout.sectionGap }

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
        // Like a VStack (an HStack at the top or bottom edge) per section, but small items
        // (rule 9a) share a line two at a time.
        return StripColumnLayout(
            spacing: StripLayout.cellSpacing(iconGap: state.itemSpacing), vertical: vertical
        ) {
            // Rule 10a: the backgrounds first, so they lie beneath the rows. The layout puts
            // each behind its section, where it moves and resizes with the rows.
            ForEach(sections, id: \.self) { section in
                StripBackgroundView(
                    style: state.background, shared: state.isScreenShared,
                    active: section == state.currentSection)
                    .layoutValue(key: SectionID.self, value: section)
                    .layoutValue(key: SectionBackdrop.self, value: true)
                    .transition(.opacity)
            }
            if state.showsPermissionWarning {
                PermissionWarningView(iconSize: iconSize, handler: state.handler, vertical: vertical)
                    .layoutValue(key: SectionID.self, value: StripSection.warning)
                    .transition(itemTransition)
            }
            ForEach(rows) { row in
                StripItemView(
                    model: row.item, iconSize: iconSize, handler: state.handler,
                    edge: state.edge, iconGap: state.itemSpacing,
                    otherSpaceOpacity: state.otherSpaceOpacity,
                    showsSpaceNumber: state.showsSpaceNumbers,
                    onFrameChange: { [state] id, frame in state.itemFrames[id] = frame },
                    announcementsWhileShared: state.isScreenShared ? state.announcementsAllowedWhileShared : nil,
                    isDragged: state.draggedID == row.id, dragActive: state.draggedID != nil)
                    .layoutValue(key: SmallCell.self, value: row.item.isSmall)
                    .layoutValue(key: SectionID.self, value: row.section)
                    .transition(itemTransition)
            }
            // The last section: the button that opens the board (rule 29), then a small handle
            // that hides the strip, or keeps one that is only out at the edge.
            BoardButtonView(edge: state.edge, iconSize: iconSize) {
                state.handler?.openBoard()
            }
            .layoutValue(key: SectionID.self, value: StripSection.handle)
            HideHandleView(mode: state.isPeeking ? .keep : .hide, edge: state.edge, iconSize: iconSize) {
                state.handler?.toggleHidden()
            }
            .layoutValue(key: SectionID.self, value: StripSection.handle)
        }
        .frame(across: thickness, vertical: vertical)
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

/// The handle that hides the strip (its last section: a small grey chevron), keeps a strip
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
        let nudge: CGFloat = mode == .keep ? -3 : 3
        return StripGlyphRow(
            symbol: edge.chevron(outward: mode == .hide), edge: edge, iconSize: iconSize, hovering: hovering,
            nudge: CGSize(width: edge.outward.width * nudge, height: edge.outward.height * nudge))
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

/// A small grey glyph as a row of the strip's last section: icon wide, about half an icon high.
/// On hover a rounded highlight appears behind it and it moves by `nudge`.
struct StripGlyphRow: View {
    let symbol: String
    var edge: StripEdge = .left
    let iconSize: Double
    let hovering: Bool
    var nudge = CGSize.zero

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: max(12, iconSize * 0.28), weight: .bold))
            .foregroundStyle(Color.primary.opacity(hovering ? 0.9 : 0.45))
            .offset(x: hovering ? nudge.width : 0, y: hovering ? nudge.height : 0)
            .frame(along: max(26, iconSize * 0.56), across: iconSize, vertical: edge.isVertical)
            .background(shape.fill(Color.primary.opacity(hovering ? 0.14 : 0)))
            .overlay(shape.strokeBorder(Color.primary.opacity(hovering ? 0.18 : 0), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// Rule 29: the button that opens the board, the row before the hide handle.
struct BoardButtonView: View {
    var edge: StripEdge = .left
    let iconSize: Double
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        StripGlyphRow(symbol: "square.grid.2x2.fill", edge: edge, iconSize: iconSize, hovering: hovering)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .help("Show all windows")
            .accessibilityElement()
            .accessibilityLabel("Show all windows")
            .accessibilityAddTraits(.isButton)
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
