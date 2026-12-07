import AppKit
import SidestageCore

/// Pops up an NSMenu listing windows; the chosen one is reported through `onChoose`.
@MainActor
final class WindowListMenu: NSObject {
    private let windows: [WindowInfo]
    private let snapshot: SystemSnapshot
    private let onChoose: (WindowInfo) -> Void

    init(windows: [WindowInfo], snapshot: SystemSnapshot, onChoose: @escaping (WindowInfo) -> Void) {
        self.windows = windows
        self.snapshot = snapshot
        self.onChoose = onChoose
    }

    /// Where the menu's top-left corner goes so that it opens beside the item at `anchor`,
    /// toward the screen's interior. Coordinates of the flipped hosting view.
    static func origin(anchor: CGRect, menuSize: CGSize, edge: StripEdge) -> CGPoint {
        let gap: CGFloat = 4
        switch edge {
        case .left: return CGPoint(x: anchor.maxX + gap, y: anchor.minY)
        case .right: return CGPoint(x: anchor.minX - gap - menuSize.width, y: anchor.minY)
        case .top: return CGPoint(x: anchor.minX, y: anchor.maxY + gap)
        case .bottom: return CGPoint(x: anchor.minX, y: anchor.minY - gap - menuSize.height)
        }
    }

    func popUp(beside anchor: CGRect, edge: StripEdge, in view: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let active = Set(snapshot.activeStage)
        var previousWasCurrent: Bool?
        for window in windows {
            let isCurrent = window.spaceID == snapshot.currentSpaceID
            if let previous = previousWasCurrent, previous, !isCurrent {
                menu.addItem(.separator())
            }
            previousWasCurrent = isCurrent
            var title = window.chooserLabel
            if window.isMinimized { title += " (minimized)" }
            let item = NSMenuItem(title: title, action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = window
            item.state = active.contains(window.id) ? .on : .off
            menu.addItem(item)
        }
        let point = Self.origin(anchor: anchor, menuSize: menu.size, edge: edge)
        menu.popUp(positioning: nil, at: point, in: view)
    }

    @objc private func chosen(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? WindowInfo else { return }
        onChoose(window)
    }
}
