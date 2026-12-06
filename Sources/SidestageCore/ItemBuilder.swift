// Stages to items (DESIGN.md rules 4-7). Pure function; calls no other task's code.

public enum ItemBuilder {
    /// Builds app-group items from the current Space's stages (rules 4-7).
    public static func build(stages: [StageGroup], snapshot: SystemSnapshot) -> [AppGroupItem] {
        let kept = sanitize(stages: stages, snapshot: snapshot)

        // Rule 4: merge stages with an identical app set, keeping first-seen key order.
        var keyOrder: [ItemKey] = []
        var groups: [ItemKey: [SanitizedStage]] = [:]
        for stage in kept {
            let key = ItemKey(appIDs: stage.windows.map(\.appID))
            if groups[key] == nil {
                keyOrder.append(key)
                groups[key] = []
            }
            groups[key, default: []].append(stage)
        }

        var built: [(lead: LeadKey, item: AppGroupItem)] = []
        built.reserveCapacity(keyOrder.count)

        for key in keyOrder {
            guard let members = groups[key], !members.isEmpty else { continue }

            // item.stages: most recent first, by the stage's first window.
            let ordered = members.sorted { precedes($0.windows[0], $1.windows[0]) }
            let stageGroups = ordered.map {
                StageGroup(windowIDs: $0.windows.map(\.id), isActive: $0.isActive)
            }

            // Rule 5: apps ordered by their best (lowest) window order, ties by appID.
            var bestOrder: [AppID: Int] = [:]
            for stage in members {
                for window in stage.windows {
                    let current = bestOrder[window.appID] ?? Int.max
                    bestOrder[window.appID] = min(current, window.order)
                }
            }
            let appIDs = key.appIDs.sorted { lhs, rhs in
                let l = bestOrder[lhs] ?? Int.max
                let r = bestOrder[rhs] ?? Int.max
                return l != r ? l < r : lhs < rhs
            }

            // Rule 7: active iff some stage is active. Frontmost app is not consulted.
            let isActive = stageGroups.contains { $0.isActive }

            // Rule 6: several stages, several windows of one app without Stage Manager, or a
            // single-app item whose app has windows elsewhere.
            let hasMultiWindowLook: Bool
            if stageGroups.count > 1 {
                hasMultiWindowLook = true
            } else if !snapshot.stageManagerEnabled, appIDs.count == 1, stageGroups[0].windowIDs.count > 1 {
                hasMultiWindowLook = true
            } else if appIDs.count == 1, let app = appIDs.first {
                hasMultiWindowLook = snapshot.windows.contains {
                    $0.appID == app && $0.spaceID != snapshot.currentSpaceID
                }
            } else {
                hasMultiWindowLook = false
            }

            let item = AppGroupItem(
                key: key,
                appIDs: appIDs,
                stages: stageGroups,
                isActive: isActive,
                hasMultiWindowLook: hasMultiWindowLook
            )
            let lead = LeadKey(order: ordered[0].windows[0].order, id: ordered[0].windows[0].id)
            built.append((lead, item))
        }

        // Output: most recent first, by the first stage's first window.
        built.sort { $0.lead < $1.lead }
        return built.map(\.item)
    }

    // MARK: - Private helpers

    /// A stage after sanitization: windows exist, are on the current Space, are not minimized
    /// and are sorted front-to-back. `windows` is never empty.
    private struct SanitizedStage {
        var windows: [WindowInfo]
        var isActive: Bool
    }

    /// Ordering key of an item: (order, id) of its first window.
    private struct LeadKey: Comparable {
        var order: Int
        var id: WindowID

        static func < (lhs: LeadKey, rhs: LeadKey) -> Bool {
            (lhs.order, lhs.id) < (rhs.order, rhs.id)
        }
    }

    /// Front-to-back ordering of windows: (order, id) ascending.
    private static func precedes(_ a: WindowInfo, _ b: WindowInfo) -> Bool {
        (a.order, a.id) < (b.order, b.id)
    }

    /// Step 1: keeps only usable windows, first-wins across stages, drops empty stages and
    /// keeps at most one active stage (the first surviving one).
    private static func sanitize(stages: [StageGroup], snapshot: SystemSnapshot) -> [SanitizedStage] {
        let byID = snapshot.windowsByID
        let currentSpace = snapshot.currentSpaceID
        var used = Set<WindowID>()
        var kept: [SanitizedStage] = []

        for stage in stages {
            var windows: [WindowInfo] = []
            for id in stage.windowIDs {
                guard let window = byID[id],
                      window.spaceID == currentSpace,
                      !window.isMinimized,
                      !window.appID.isEmpty,
                      !used.contains(id)
                else { continue }
                used.insert(id)
                windows.append(window)
            }
            guard !windows.isEmpty else { continue }
            windows.sort { precedes($0, $1) }
            kept.append(SanitizedStage(windows: windows, isActive: stage.isActive))
        }

        var sawActive = false
        for index in kept.indices where kept[index].isActive {
            if sawActive {
                kept[index].isActive = false
            } else {
                sawActive = true
            }
        }
        return kept
    }
}
