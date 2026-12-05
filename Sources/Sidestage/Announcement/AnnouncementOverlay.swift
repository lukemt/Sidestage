// The announcement panel (rule 24): a transparent panel the size of the strip's screen, in
// which SwiftUI draws one glass card and animates it — appearing, flying into the strip item,
// fading. That panel always ignores the mouse: a screen-sized window that takes mouse events
// swallows clicks even where it draws nothing. Clicks on the card land on a second, invisible
// panel of the card's size above it, there only while the card is showing.

import AppKit
import Observation
import SwiftUI

/// Sizes of the announcement card.
enum AnnouncementLayout {
    static let cornerRadius: CGFloat = 22
    static let iconSize: CGFloat = 56
    static let iconSpacing: CGFloat = 16
    static let textMaxWidth: CGFloat = 520
    static let maxLines = 6
    static let horizontalPadding: CGFloat = 22
    static let verticalPadding: CGFloat = 18
    /// The widest card: the text at its widest plus icon and padding.
    static var maxCardWidth: CGFloat {
        textMaxWidth + iconSize + iconSpacing + 2 * horizontalPadding
    }
}

/// Never key or main: the panel takes no focus from the app the user is in.
final class AnnouncementPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the clicks on the card: an invisible view in a panel of the card's size.
final class AnnouncementClickView: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

/// What the overlay view draws; positions are in the panel's flipped (top-left) coordinates.
@MainActor
@Observable
final class AnnouncementViewState {
    var content: AnnouncementContent?
    var cardSize: CGSize = .zero
    var center: CGPoint = .zero
    var scale: CGFloat = 1
    var opacity: Double = 1
}

/// The card: app icon, app name small above, the message large.
struct AnnouncementCardView: View {
    let content: AnnouncementContent

    var body: some View {
        HStack(alignment: .center, spacing: AnnouncementLayout.iconSpacing) {
            Image(nsImage: content.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: AnnouncementLayout.iconSize, height: AnnouncementLayout.iconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(content.appName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(content.text)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(AnnouncementLayout.maxLines)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The text wraps at `textMaxWidth`: `measure` proposes `maxCardWidth`, which
            // leaves exactly that much beside the icon.
        }
        .padding(.horizontal, AnnouncementLayout.horizontalPadding)
        .padding(.vertical, AnnouncementLayout.verticalPadding)
        .glassEffect(.regular, in: .rect(cornerRadius: AnnouncementLayout.cornerRadius))
        .accessibilityElement(children: .combine)
    }
}

struct AnnouncementOverlayView: View {
    let state: AnnouncementViewState

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let content = state.content {
                AnnouncementCardView(content: content)
                    .frame(width: state.cardSize.width, height: state.cardSize.height)
                    .scaleEffect(state.scale)
                    .opacity(state.opacity)
                    .position(state.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The real `AnnouncementDisplay`.
@MainActor
final class AnnouncementOverlay: AnnouncementDisplay {
    let panel: AnnouncementPanel
    let state = AnnouncementViewState()
    let hostingView: FirstMouseHostingView<AnnouncementOverlayView>
    /// The invisible panel over the card that takes its clicks.
    let clickPanel: AnnouncementPanel
    private let clickView = AnnouncementClickView()
    var onClick: (() -> Void)? {
        get { clickView.onClick }
        set { clickView.onClick = newValue }
    }
    /// The screen the card is shown on: the strip's screen (the primary display).
    private let screen: () -> NSScreen?

    init(screen: @escaping () -> NSScreen? = { NSScreen.screens.first ?? NSScreen.main }) {
        self.screen = screen
        hostingView = FirstMouseHostingView(rootView: AnnouncementOverlayView(state: state))
        hostingView.sizingOptions = []
        panel = AnnouncementPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.level = .statusBar
        // Also on full-screen Spaces: an announcement there fades out in place.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = true
        panel.contentView = hostingView

        clickPanel = AnnouncementPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        clickPanel.level = .statusBar
        clickPanel.collectionBehavior = panel.collectionBehavior
        clickPanel.hidesOnDeactivate = false
        clickPanel.canHide = false
        clickPanel.isOpaque = false
        // Not quite clear: the window server lets clicks through fully transparent pixels.
        clickPanel.backgroundColor = NSColor(white: 0, alpha: 0.001)
        clickPanel.hasShadow = false
        clickPanel.isMovable = false
        clickPanel.animationBehavior = .none
        clickPanel.isReleasedWhenClosed = false
        clickPanel.becomesKeyOnlyIfNeeded = true
        clickPanel.contentView = clickView
    }

    /// Takes the card's clicks, or stops taking them.
    private func setClickable(_ frame: CGRect?) {
        if let frame {
            clickPanel.setFrame(frame, display: false)
            clickPanel.orderFrontRegardless()
        } else {
            clickPanel.orderOut(nil)
        }
    }

    /// The card's size for `content`: the text wraps at `textMaxWidth`.
    static func measure(_ content: AnnouncementContent) -> CGSize {
        let controller = NSHostingController(rootView: AnnouncementCardView(content: content))
        let size = controller.sizeThatFits(in: CGSize(width: AnnouncementLayout.maxCardWidth, height: 2000))
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    func show(_ content: AnnouncementContent, reduceMotion: Bool) -> CGRect? {
        guard let screen = screen() else { return nil }
        let size = Self.measure(content)
        let frame = AnnouncementPanelController.panelFrame(contentSize: size, visibleFrame: screen.visibleFrame)
        panel.setFrame(screen.frame, display: false)
        hostingView.frame = CGRect(origin: .zero, size: screen.frame.size)
        state.content = nil
        state.cardSize = frame.size
        state.center = local(CGPoint(x: frame.midX, y: frame.midY), in: screen.frame)
        state.scale = reduceMotion ? 1 : 0.92
        state.opacity = 0
        state.content = content
        hostingView.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        setClickable(frame)
        // Next turn of the run loop, so the start values are on screen before they animate.
        DispatchQueue.main.async { [state] in
            withAnimation(reduceMotion ? .easeOut(duration: 0.25) : .spring(duration: 0.25, bounce: 0.2)) {
                state.scale = 1
                state.opacity = 1
            }
        }
        return frame
    }

    func fly(to rect: CGRect, duration: TimeInterval) {
        setClickable(nil)
        let origin = panel.frame
        let scale = state.cardSize.width > 0 ? rect.width / state.cardSize.width : 0.05
        withAnimation(.easeIn(duration: duration)) {
            state.center = local(CGPoint(x: rect.midX, y: rect.midY), in: origin)
            state.scale = scale
        }
        withAnimation(.easeIn(duration: duration / 3).delay(duration * 2 / 3)) {
            state.opacity = 0
        }
    }

    func fade(duration: TimeInterval) {
        setClickable(nil)
        withAnimation(.easeOut(duration: duration)) {
            state.opacity = 0
        }
    }

    func hide() {
        setClickable(nil)
        panel.orderOut(nil)
        state.content = nil
    }

    /// A screen point (bottom-left origin) in the panel's flipped coordinates.
    private func local(_ point: CGPoint, in panelFrame: CGRect) -> CGPoint {
        CGPoint(x: point.x - panelFrame.minX, y: panelFrame.maxY - point.y)
    }
}
