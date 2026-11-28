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

    func popUp(at point: NSPoint, in view: NSView) {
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
        menu.popUp(positioning: nil, at: point, in: view)
    }

    @objc private func chosen(_ sender: NSMenuItem) {
        guard let window = sender.representedObject as? WindowInfo else { return }
        onChoose(window)
    }
}
