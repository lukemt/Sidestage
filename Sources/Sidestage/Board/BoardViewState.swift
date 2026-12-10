// Rule 29: what the board draws, and the intents its views raise.

import AppKit
import Observation
import SidestageCore
import SidestageSystem
import SwiftUI

/// An app of the third area: installed or running, without a window.
struct BoardApp: Identifiable, Equatable {
    let id: AppID
    let name: String
    /// Running without a window: it has a dot, like in the Dock.
    let isRunning: Bool

    /// The third area: the installed apps and the running ones, each once, without those that
    /// have a window on the board and without Sidestage itself; sorted by name.
    static func list(
        installed: [InstalledApp], running: [(id: AppID, name: String)],
        withWindows: Set<AppID>, own: AppID
    ) -> [BoardApp] {
        let runningIDs = Set(running.map(\.id))
        var seen = withWindows.union([own])
        var apps: [BoardApp] = []
        for app in installed where seen.insert(app.appID).inserted {
            apps.append(BoardApp(id: app.appID, name: app.name, isRunning: runningIDs.contains(app.appID)))
        }
        for app in running where seen.insert(app.id).inserted {
            apps.append(BoardApp(id: app.id, name: app.name, isRunning: true))
        }
        return apps.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

/// User intents raised by the board's views. Implemented by its panel controller.
@MainActor
protocol BoardActionHandler: AnyObject {
    /// Click on a window: the board closes and the window comes forward.
    func activate(_ window: WindowInfo)
    /// Click on an app of the third area: the board closes and the app opens.
    func open(app: AppID)
    /// Click beside the card.
    func close()
    /// The "Allow…" button of the Screen Recording notice.
    func requestPermission()
}

@MainActor
@Observable
final class BoardViewState {
    var board = Board.empty
    var apps: [BoardApp] = []
    /// Titles read with the Screen Recording permission, for windows the inventory has none for.
    var titles: [WindowID: String] = [:]
    /// Window images need the Screen Recording permission, and it is not granted.
    var needsPermission = false
    /// False until the panel is on screen: the card then appears.
    var isVisible = false
    /// The usable screen, and its distance from the edges of the panel (the whole screen).
    var available = CGSize.zero
    var insets = EdgeInsets()
    let thumbnails: ThumbnailStore

    @ObservationIgnored weak var handler: BoardActionHandler?

    init(thumbnails: ThumbnailStore) {
        self.thumbnails = thumbnails
    }

    /// The title under a window's tile: its own, else the app's name.
    func title(of window: WindowInfo) -> String {
        if let title = window.title, title.contains(where: { !$0.isWhitespace }) { return title }
        return titles[window.id] ?? window.appName
    }
}
