import AppKit
import SidestageCore
import SwiftUI

/// One strip item: one or more app icons in a cell of width `StripLayout.panelWidth` and height
/// `StripLayout.cellHeight`. Reports clicks and context-menu intents through the handler.
struct StripItemView: View {
    let model: StripItemViewModel
    let iconSize: Double
    let handler: StripActionHandler?
    /// The strip's screen edge: the active marker is on that side.
    var edge: StripEdge = .left
    /// Distance between the icon squares of neighbouring items.
    var iconGap: Double = SidestageSettings.defaultItemSpacing
    /// Opacity of an item whose windows are all on other Spaces.
    var otherSpaceOpacity: Double = SidestageSettings.defaultOtherSpaceOpacity
    /// Draw the desktop-number badge on such an item.
    var showsSpaceNumber: Bool = true
    /// Receives the item's frame in `StripLayout.coordinateSpaceName` whenever it changes, and
    /// nil when the item goes away.
    var onFrameChange: ((String, CGRect?) -> Void)? = nil
    /// Rule 28a: while the screen is shared, whether announcements are shown during this share
    /// (the context menu then offers the toggle); nil when the screen is not shared.
    var announcementsWhileShared: Bool? = nil
    /// Rule 11a: this item is being dragged; here it is only the gap it left.
    var isDragged = false
    /// Rule 11a: some item is being dragged; nothing reacts to the pointer passing over it.
    var dragActive = false

    /// Colour fades together with the opacity; at full opacity the item looks like any other.
    private var otherSpaceSaturation: Double {
        min(1, max(0.2, 1 - (1 - otherSpaceOpacity) * 1.625))
    }

    @State private var hovering = false
    @State private var anchorFrame: CGRect = .zero
    /// True while the drag gesture runs; falls back to false when it ends or is cancelled.
    @GestureState private var dragging = false

    /// Edge length the icons are drawn at: `iconSize`, or the half-size icon of a small item
    /// (rule 9a), two of which fill one icon width.
    private var drawSize: Double {
        model.isSmall ? StripLayout.smallIconSide(iconSize: iconSize) : iconSize
    }

    var body: some View {
        let iconSize = drawSize
        let width = model.isSmall
            ? StripLayout.smallCellWidth(iconSize: self.iconSize)
            : StripLayout.panelWidth(iconSize: self.iconSize)
        let side = iconSize + StripLayout.highlightMargin
        let height = StripLayout.cellHeight(
            iconSize: iconSize, iconGap: iconGap, isActive: model.isActive)
        ZStack {
            if model.isActive {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.30))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.accentColor.opacity(0.7), lineWidth: 1)
                    )
                    .frame(width: side, height: side)
                    .transition(.opacity)
            }
            iconGroup
                .saturation(model.elsewhereBadge == nil ? 1 : otherSpaceSaturation)
                .opacity(model.elsewhereBadge == nil ? 1 : otherSpaceOpacity)
                // Rule 23: a one-app item carries its look over the whole icon square.
                .statusLayer(model.icons.count == 1 ? model.look(at: 0) : nil, side: iconSize)
                .scaleEffect(hovering && !dragActive ? 1.08 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
            if showsSpaceNumber, !model.isSmall, let badge = model.elsewhereBadge {
                Text(badge)
                    .font(.system(size: max(9, iconSize * 0.22), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(minWidth: iconSize * 0.36, minHeight: iconSize * 0.36)
                    .background(Circle().fill(Color.black.opacity(0.72)))
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 0.5))
                    .frame(width: iconSize, height: iconSize, alignment: .bottomTrailing)
                    .offset(x: 3, y: 3)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height)
        .overlay(alignment: edge.alignment) {
            if model.isActive {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(
                        width: edge.isVertical ? 3 : iconSize * 0.45,
                        height: edge.isVertical ? iconSize * 0.45 : 3)
                    .padding(1)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isActive)
        // Still there for the layout and for the gesture that drags it, but not to the eye.
        .opacity(isDragged ? 0.001 : 1)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(StripLayout.coordinateSpaceName))
        } action: { newFrame in
            anchorFrame = newFrame
            onFrameChange?(model.id, newFrame)
        }
        .onDisappear { onFrameChange?(model.id, nil) }
        .onTapGesture {
            handler?.click(itemID: model.id, anchor: anchorFrame)
        }
        .gesture(model.isDraggable ? reorderGesture : nil)
        .onChange(of: dragging) { _, isDragging in
            if !isDragging { handler?.endDrag() }
        }
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(model.isActive ? [.isButton, .isSelected] : .isButton)
        .contextMenu {
            if model.fullScreenTitle == nil && !model.isStatusItem {
                // Rule 11: the two pins. Rule 20: no pinning while the item is live.
                pinToggle("Keep in Strip", .small)
                pinToggle("Keep Large", .large)
                Divider()
            }
            if let allowed = announcementsWhileShared {
                AnnouncementsWhileSharedToggle(allowed: allowed, handler: handler)
                Divider()
            }
            Button("Settings…") { handler?.openSettings() }
            Button("Quit Sidestage") { handler?.quit() }
        }
    }

    /// Rule 11a: moving the pointer 4 pt with the button down lifts the item; less is a click.
    private var reorderGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(StripLayout.coordinateSpaceName))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                handler?.drag(itemID: model.id, from: value.startLocation, to: value.location)
            }
    }

    /// Pins the item's key at `level`; turning the set one off unpins it.
    private func pinToggle(_ title: String, _ level: PinLevel) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: { model.pin == level },
                set: { handler?.setPin(itemID: model.id, level: $0 ? level : nil) })
        )
        .disabled(model.isLive)
    }

    private var label: String {
        let names = model.appNames.joined(separator: " + ")
        if model.isStatusItem { return names + " — no window" }
        if let title = model.fullScreenTitle {
            return (title.isEmpty || title == names ? names : "\(title) — \(names)") + " — full screen"
        }
        guard let badge = model.elsewhereBadge else { return names }
        if badge == "⤢" { return names + " — full screen" }
        return Int(badge) != nil ? names + " — on Desktop \(badge)" : names + " — on another desktop"
    }

    /// The icons inside an `iconSize` square, centred in the cell.
    /// - One app, one window: the icon at full size.
    /// - Multi-window look: a pile of the same icon, the front one at the bottom and smaller,
    ///   dimmer copies peeking out above it: one copy for two windows, two for more.
    /// - Several apps sharing a stage: the icons overlapping along the diagonal.
    private var iconGroup: some View {
        let icons = Array(model.icons.prefix(3))
        return ZStack {
            if model.fullScreenTitle != nil, let image = icons.first {
                screenTile(image)
            } else if icons.count == 1, let image = icons.first {
                if model.hasMultiWindowLook {
                    if model.pileLayers == 2 {
                        // Exactly two windows: two layers, so the pile does not promise more.
                        pileLayer(image, scale: 0.70, top: 0.02, opacity: 0.6)
                        pileLayer(image, scale: 0.86, top: 0.14, opacity: 1)
                    } else {
                        pileLayer(image, scale: 0.58, top: 0.0, opacity: 0.45)
                        pileLayer(image, scale: 0.70, top: 0.08, opacity: 0.72)
                        pileLayer(image, scale: 0.82, top: 0.18, opacity: 1)
                    }
                } else {
                    iconImage(image, side: drawSize)
                }
            } else {
                let glyph = drawSize * 0.72
                let step = icons.count > 1
                    ? (drawSize - glyph) / CGFloat(icons.count - 1)
                    : 0
                ForEach(Array(icons.enumerated()), id: \.offset) { index, image in
                    iconImage(image, side: glyph)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                        // Rule 23: the look belongs to the icon of the app with the status.
                        .statusLayer(model.look(at: index), side: glyph)
                        .frame(width: drawSize, height: drawSize, alignment: .topLeading)
                        .offset(x: CGFloat(index) * step, y: CGFloat(index) * step)
                        .zIndex(Double(icons.count - index))
                }
            }
        }
        .frame(width: drawSize, height: drawSize)
    }

    /// One icon of the pile: `scale` of the cell, horizontally centred, its top edge `top`
    /// (a fraction of the cell) below the cell's top.
    /// Back layers fade instead of darkening, so dark icons stay visible on a dark strip; the
    /// shadow separates each layer from the one behind it.
    private func pileLayer(_ image: NSImage, scale: CGFloat, top: CGFloat, opacity: Double) -> some View {
        iconImage(image, side: drawSize * scale)
            .opacity(opacity)
            .shadow(color: .black.opacity(0.45), radius: 1.5, y: -1)
            .frame(width: drawSize, height: drawSize, alignment: .top)
            .offset(y: drawSize * top)
    }

    /// Rule 18: a full-screen window — the icon on a small dark screen, the screen as wide as
    /// an icon and flatter, so it reads as a display and not as an app tile.
    private func screenTile(_ image: NSImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: drawSize * 0.14, style: .continuous)
        return ZStack {
            shape.fill(Color.black.opacity(0.82))
            shape.strokeBorder(Color.white.opacity(0.38), lineWidth: 1)
            iconImage(image, side: drawSize * 0.5)
        }
        .frame(width: drawSize * 0.94, height: drawSize * 0.68)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
    }

    private func iconImage(_ image: NSImage, side: CGFloat) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: side, height: side)
    }
}
