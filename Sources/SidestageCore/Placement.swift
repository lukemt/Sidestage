// Where the strip sits (DESIGN.md rule 13b).

/// Setting `stripPosition`.
public enum StripPosition: String, Sendable, Hashable, Codable, CaseIterable {
    /// The first free side of left, right, bottom (`StripPlacement`).
    case automatic
    case left
    case right
    case top
    case bottom
}

/// The screen edge the Dock sits on.
public enum DockSide: String, Sendable, Hashable, Codable {
    case left
    case bottom
    case right
}

/// The Dock as far as the strip's place depends on it.
public struct DockPlacement: Sendable, Hashable, Codable {
    public var side: DockSide
    /// "Automatically hide and show the Dock".
    public var autohides: Bool

    /// The system's own defaults: at the bottom, always there.
    public init(side: DockSide = .bottom, autohides: Bool = false) {
        self.side = side
        self.autohides = autohides
    }
}

public enum StripPlacement {
    /// The edge the strip sits on. `automatic` takes the first free side of left, right,
    /// bottom. A side is taken by Stage Manager's own strip while Stage Manager is on (the
    /// left one, or the right one when the Dock is on the left) and by a Dock that does not
    /// hide itself.
    public static func edge(position: StripPosition, dock: DockPlacement, stageManager: Bool) -> StripEdge {
        switch position {
        case .left: return .left
        case .right: return .right
        case .top: return .top
        case .bottom: return .bottom
        case .automatic:
            var taken: Set<StripEdge> = []
            if stageManager { taken.insert(dock.side == .left ? .right : .left) }
            if !dock.autohides {
                switch dock.side {
                case .left: taken.insert(.left)
                case .right: taken.insert(.right)
                case .bottom: taken.insert(.bottom)
                }
            }
            return [StripEdge.left, .right, .bottom].first { !taken.contains($0) } ?? .left
        }
    }
}
