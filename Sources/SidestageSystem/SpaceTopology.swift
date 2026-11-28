import AppKit
import SidestageCore

public struct SpaceDescriptor: Sendable, Hashable, Codable {
    public var id: SpaceID
    public var kind: SpaceKind
    /// 1-based position among user Spaces (all displays, CGSCopyManagedDisplaySpaces order); nil for full-screen.
    public var userIndex: Int?
    public var fullscreenWindowID: WindowID?
    public var fullscreenPID: Int32?
    public var displayIdentifier: String?
    public var isCurrentOnDisplay: Bool
}

enum SpaceTopology {
    static func parse(_ displays: [[String: Any]]) -> [SpaceDescriptor] {
        var result: [SpaceDescriptor] = []
        var seen = Set<SpaceID>()
        var userCounter = 0
        for display in displays {
            let spaces = display["Spaces"] as? [[String: Any]] ?? []
            let identifier = display["Display Identifier"] as? String
            let currentID = ((display["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
            for space in spaces {
                guard let id = (space["id64"] as? NSNumber)?.uint64Value, id != 0,
                    !seen.contains(id)
                else { continue }
                let type = (space["type"] as? NSNumber)?.intValue
                let kind: SpaceKind
                switch type {
                case PrivateAPI.spaceTypeUser: kind = .user
                case PrivateAPI.spaceTypeFullscreen: kind = .fullscreen
                default: continue
                }
                seen.insert(id)
                var index: Int?
                var fsWID: WindowID?
                var fsPID: Int32?
                if kind == .user {
                    userCounter += 1
                    index = userCounter
                } else {
                    fsWID = (space["fs_wid"] as? NSNumber)?.uint32Value
                    fsPID = (space["pid"] as? NSNumber)?.int32Value
                }
                result.append(
                    SpaceDescriptor(
                        id: id, kind: kind, userIndex: index, fullscreenWindowID: fsWID,
                        fullscreenPID: fsPID, displayIdentifier: identifier,
                        isCurrentOnDisplay: currentID == id))
            }
        }
        return result
    }
}
