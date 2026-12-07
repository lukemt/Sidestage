/// The screen edge the strip sits on.
public enum StripEdge: String, Sendable, Hashable, Codable {
    case left
    case right
    case top
    case bottom

    /// The strip is a column (left, right) and not a row.
    public var isVertical: Bool { self == .left || self == .right }
}

/// Rule 13a: a hidden strip comes out while the pointer is at its screen edge. The states of
/// that, and what a pointer move or the end of a delay makes of them. Pure; the app owns the
/// timer and reads the pointer.
public enum EdgePeek: Sendable, Hashable {
    /// Not drawn.
    case hidden
    /// The pointer touches the edge; the reveal delay runs.
    case revealPending
    /// Drawn; the pointer is in the band.
    case peeking
    /// Drawn; the pointer left the band and the hide delay runs.
    case hidePending

    /// The strip is drawn.
    public var isRevealed: Bool { self == .peeking || self == .hidePending }
    /// A delay runs.
    public var isPending: Bool { self == .revealPending || self == .hidePending }

    /// The pointer moved. `onEdge`: it touches the strip's screen edge with no button down;
    /// `inBand`: it is over the strip or in the zone beside it; `instant`: no reveal delay.
    public func moved(onEdge: Bool, inBand: Bool, instant: Bool) -> EdgePeek {
        switch self {
        case .hidden: onEdge ? (instant ? .peeking : .revealPending) : .hidden
        case .revealPending: onEdge ? .revealPending : .hidden
        case .peeking, .hidePending: inBand ? .peeking : .hidePending
        }
    }

    /// The delay that was running has passed; the pointer was read again. `held`: something
    /// keeps the strip out (a drag, an open menu) — it then waits on.
    public func elapsed(onEdge: Bool, inBand: Bool, held: Bool) -> EdgePeek {
        switch self {
        case .revealPending: onEdge ? .peeking : .hidden
        case .hidePending: inBand ? .peeking : (held ? .hidePending : .hidden)
        case .hidden, .peeking: self
        }
    }
}
