import AppKit
import ApplicationServices
import SidestageCore

@MainActor
public final class SystemStageReader: StageReader {
    private static let windowManagerBundleID = "com.apple.WindowManager"
    private static let maxDepth = 5
    private static let maxNodes = 300

    public init() {}

    /// CFPreferences com.apple.WindowManager "GloballyEnabled"; nil when unreadable.
    public var isStageManagerEnabled: Bool? {
        let domain = Self.windowManagerBundleID as CFString
        CFPreferencesAppSynchronize(domain)
        let value = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, domain)
        return (value as? NSNumber)?.boolValue
    }

    public func parkedStages() -> [[WindowID]] {
        guard AX.isTrusted,
              let wm = NSRunningApplication.runningApplications(withBundleIdentifier: Self.windowManagerBundleID).first
        else { return [] }
        let root = AX.application(pid: wm.processIdentifier)

        var raw: [[WindowID]] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var head = 0
        var visited = 0
        while head < queue.count, visited < Self.maxNodes {
            let (element, depth) = queue[head]
            head += 1
            visited += 1
            if let numbers = AX.value(element, "AXWindowsIDs") as? [NSNumber], !numbers.isEmpty {
                raw.append(numbers.map { $0.uint32Value })
                continue
            }
            if depth < Self.maxDepth {
                for child in AX.children(element) { queue.append((child, depth + 1)) }
            }
        }

        var seen = Set<WindowID>()
        var stages: [[WindowID]] = []
        for stage in raw {
            var kept: [WindowID] = []
            for id in stage where seen.insert(id).inserted { kept.append(id) }
            if !kept.isEmpty { stages.append(kept) }
        }
        return stages
    }

    public func activeStage(
        currentSpaceWindows: [WindowInfo], parked: [[WindowID]], stageManagerEnabled: Bool = true
    ) -> [WindowID] {
        var onScreen = Set<WindowID>()
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        if let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] {
            for entry in list {
                guard (entry[kCGWindowLayer as String] as? Int) == 0,
                      let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value
                else { continue }
                if let visible = entry[kCGWindowIsOnscreen as String] as? Bool, !visible { continue }
                onScreen.insert(number)
            }
        }
        var degraded: AppID?
        var degradedMode = false
        // Without Stage Manager every window is on screen and none is parked: the frontmost app
        // stands for the active stage (rule 3a). Without Accessibility the same restriction
        // avoids one giant merged item.
        if !stageManagerEnabled || (!AX.isTrusted && parked.isEmpty) {
            degradedMode = true
            if let front = NSWorkspace.shared.frontmostApplication, AppIdentity.isEligible(front) {
                degraded = AppIdentity.appID(for: front)
            }
        }
        return Self.computeActiveStage(
            currentSpaceWindows: currentSpaceWindows, parked: parked,
            onScreen: onScreen, degradedFrontmostAppID: degraded, degradedMode: degradedMode)
    }

    nonisolated static func computeActiveStage(
        currentSpaceWindows: [WindowInfo], parked: [[WindowID]],
        onScreen: Set<WindowID>, degradedFrontmostAppID: AppID?, degradedMode: Bool = false
    ) -> [WindowID] {
        let parkedIDs = Set(parked.flatMap { $0 })
        var candidates = currentSpaceWindows.filter {
            !$0.isMinimized && onScreen.contains($0.id) && !parkedIDs.contains($0.id)
        }
        // Without Accessibility there are no parked stages, so every visible stage thumbnail is
        // on-screen; restricting to the frontmost app avoids one giant merged item. With AX the
        // frontmost app is never consulted (rule 7).
        candidates.sort { ($0.order, $0.id) < ($1.order, $1.id) }
        if degradedFrontmostAppID != nil || degradedMode {
            var app = degradedFrontmostAppID
            if app == nil || !candidates.contains(where: { $0.appID == app }) {
                // Frontmost app is not represented here: use the app of the topmost window.
                app = candidates.first?.appID
            }
            if let app { candidates = candidates.filter { $0.appID == app } }
        }
        var seen = Set<WindowID>()
        return candidates.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
    }
}
