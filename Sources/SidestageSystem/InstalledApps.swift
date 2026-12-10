// Rule 29: the apps installed on this Mac, for the board's third area.

import AppKit
import SidestageCore

public struct InstalledApp: Sendable, Hashable, Identifiable {
    /// The bundle identifier.
    public var appID: AppID
    /// The name the Finder shows, without ".app".
    public var name: String
    public var url: URL

    public var id: AppID { appID }

    public init(appID: AppID, name: String, url: URL) {
        self.appID = appID
        self.name = name
        self.url = url
    }
}

public enum InstalledApps {
    /// The folders apps are installed in. Each is read with one level of folders inside it
    /// (Utilities, a browser's web apps).
    public static var defaultFolders: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
    }

    /// Apps that live outside those folders.
    public static let defaultExtraApps = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]

    /// Every app bundle in `folders` and `extraApps`, once per bundle identifier (the first
    /// found wins), sorted by name. Reads the disk: call it off the main thread.
    ///
    /// `isOffered` leaves out the apps the system itself does not offer: ones Launch Services
    /// cannot find by their identifier (Boot Camp Assistant on Apple silicon, News where there
    /// is none). Such an app has no icon to show and cannot be opened by its identifier.
    public static func scan(
        folders: [URL] = defaultFolders, extraApps: [URL] = defaultExtraApps,
        isOffered: (AppID) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    ) -> [InstalledApp] {
        let files = FileManager.default
        func children(_ folder: URL) -> [URL] {
            let found = try? files.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            return (found ?? []).sorted { $0.path < $1.path }
        }
        var bundles: [URL] = []
        for folder in folders {
            for entry in children(folder) {
                if entry.pathExtension == "app" {
                    bundles.append(entry)
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    bundles += children(entry).filter { $0.pathExtension == "app" }
                }
            }
        }
        var seen = Set<AppID>()
        var apps: [InstalledApp] = []
        for url in bundles + extraApps {
            guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty, seen.insert(id).inserted,
                  isOffered(id)
            else { continue }
            var name = files.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            apps.append(InstalledApp(appID: id, name: name, url: url))
        }
        return apps.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.appID < $1.appID : order == .orderedAscending
        }
    }
}
