import AppKit
import SidestageCore

/// Rule 13a geometry: the pointer against the strip's screen edge. Screen coordinates.
enum PeekGeometry {
    /// The pointer touches the edge within this many points of it.
    static let edgeTouch: CGFloat = 2

    /// Distance of `point` from `edge` of `screen`, growing inward; nil beside the screen.
    static func depth(of point: CGPoint, from edge: StripEdge, in screen: CGRect) -> CGFloat? {
        let along = edge.isVertical ? point.y : point.x
        let range = edge.isVertical ? screen.minY...screen.maxY : screen.minX...screen.maxX
        guard range.contains(along) else { return nil }
        switch edge {
        case .left: return point.x - screen.minX
        case .right: return screen.maxX - point.x
        case .bottom: return point.y - screen.minY
        case .top: return screen.maxY - point.y
        }
    }

    /// Depth of the band a peeking strip stays out in: from the screen edge to the strip's
    /// inner side, and twice the strip's thickness beyond.
    static func bandDepth(edge: StripEdge, screen: CGRect, panel: CGRect) -> CGFloat {
        switch edge {
        case .left: panel.maxX - screen.minX + 2 * panel.width
        case .right: screen.maxX - panel.minX + 2 * panel.width
        case .bottom: panel.maxY - screen.minY + 2 * panel.height
        case .top: screen.maxY - panel.minY + 2 * panel.height
        }
    }

    /// The pointer at `depth` touches the edge / is in the band. The pointer's last row can
    /// read as the screen's far coordinate itself, so the comparison is inclusive.
    static func position(depth: CGFloat?, bandDepth: CGFloat) -> (onEdge: Bool, inBand: Bool) {
        guard let depth, depth >= -1 else { return (false, false) }
        return (depth <= edgeTouch, depth <= bandDepth)
    }
}

/// Rule 13a: brings a hidden strip out while the pointer is at its screen edge.
///
/// Watches pointer moves only while armed (the strip of the current Space is hidden), so a
/// shown strip costs nothing. Moves over Sidestage's own windows do not arrive here; that
/// counts as "still there", and the pointer is read again whenever a delay ends.
@MainActor
final class EdgePeekTracker {
    /// Where the pointer is: touching the strip's edge with no button down, inside the band.
    private let probe: () -> (onEdge: Bool, inBand: Bool)
    private let monitorsPointer: Bool
    var revealDelay: TimeInterval = 0
    var hideDelay: TimeInterval = 0.3
    /// Something keeps the strip out (an item drag).
    var isHeld: () -> Bool = { false }
    /// `isRevealed` changed.
    var onChange: (() -> Void)?

    private(set) var phase = EdgePeek.hidden
    private(set) var isArmed = false
    private var monitor: Any?
    private var timer: Task<Void, Never>?

    var isRevealed: Bool { phase.isRevealed }

    /// `monitorsPointer` off: tests drive `pointerMoved` themselves.
    init(probe: @escaping () -> (onEdge: Bool, inBand: Bool), monitorsPointer: Bool = true) {
        self.probe = probe
        self.monitorsPointer = monitorsPointer
    }

    /// Starts or stops watching. Disarming hides at once and reports nothing.
    func setArmed(_ armed: Bool) {
        guard armed != isArmed else { return }
        isArmed = armed
        if armed {
            guard monitorsPointer else { return }
            monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved() }
            }
        } else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            timer?.cancel()
            timer = nil
            phase = .hidden
        }
    }

    func pointerMoved() {
        guard isArmed else { return }
        let pointer = probe()
        enter(phase.moved(onEdge: pointer.onEdge, inBand: pointer.inBand, instant: revealDelay <= 0))
    }

    private func enter(_ next: EdgePeek) {
        let previous = phase
        guard next != previous else { return }
        phase = next
        timer?.cancel()
        timer = nil
        if next.isPending { wait() }
        if next.isRevealed != previous.isRevealed { onChange?() }
    }

    private func wait() {
        let delay = phase == .revealPending ? revealDelay : hideDelay
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled, let self else { return }
            let pointer = probe()
            // A menu of the strip tracks the pointer in a run loop mode of its own.
            let held = isHeld() || RunLoop.current.currentMode == .eventTracking
            let next = phase.elapsed(onEdge: pointer.onEdge, inBand: pointer.inBand, held: held)
            if next == phase, next.isPending { wait() } else { enter(next) }
        }
    }
}
