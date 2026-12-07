import Foundation
import Testing
@testable import Sidestage

@MainActor
@Suite("EdgePeekTracker")
struct EdgePeekTrackerTests {
    final class Pointer {
        var onEdge = false
        var inBand = false
        func set(_ onEdge: Bool, _ inBand: Bool) {
            self.onEdge = onEdge
            self.inBand = inBand
        }
    }

    private func rig(revealDelay: TimeInterval = 0) -> (EdgePeekTracker, Pointer, () -> Int) {
        let pointer = Pointer()
        let tracker = EdgePeekTracker(probe: { (pointer.onEdge, pointer.inBand) }, monitorsPointer: false)
        tracker.revealDelay = revealDelay
        tracker.hideDelay = 0.02
        final class Counter { var n = 0 }
        let changes = Counter()
        tracker.onChange = { changes.n += 1 }
        return (tracker, pointer, { changes.n })
    }

    private func pause(_ seconds: TimeInterval = 0.12) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    /// Waits until `condition` holds; the main actor is busy while the suites run together.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 where !condition() { await pause(0.02) }
        return condition()
    }

    @Test func revealsAndHides() async {
        let (tracker, pointer, changes) = rig()
        tracker.setArmed(true)
        pointer.set(true, true)
        tracker.pointerMoved()
        #expect(tracker.isRevealed && changes() == 1)

        // In the band: it stays, however long.
        pointer.set(false, true)
        tracker.pointerMoved()
        await pause()
        #expect(tracker.isRevealed)

        // Out of it: gone after the delay, not before.
        pointer.set(false, false)
        tracker.pointerMoved()
        #expect(tracker.isRevealed)
        #expect(await eventually { !tracker.isRevealed })
        #expect(changes() == 2)
    }

    @Test func comingBackOverTheStripKeepsIt() async {
        let (tracker, pointer, changes) = rig()
        tracker.setArmed(true)
        pointer.set(true, true)
        tracker.pointerMoved()
        pointer.set(false, false)
        tracker.pointerMoved()
        // Back on the strip: no move is reported there, the pointer is read when the delay ends.
        pointer.set(false, true)
        await pause()
        #expect(tracker.isRevealed && changes() == 1)
    }

    @Test func revealDelayWaits() async {
        let (tracker, pointer, _) = rig(revealDelay: 0.05)
        tracker.setArmed(true)
        pointer.set(true, true)
        tracker.pointerMoved()
        #expect(!tracker.isRevealed)
        #expect(await eventually { tracker.isRevealed })

        // Only brushing the edge: nothing.
        let (brushed, other, changes) = rig(revealDelay: 0.05)
        brushed.setArmed(true)
        other.set(true, true)
        brushed.pointerMoved()
        other.set(false, true)
        brushed.pointerMoved()
        await pause()
        #expect(!brushed.isRevealed && changes() == 0)
    }

    @Test func staysOutWhileHeld() async {
        let (tracker, pointer, _) = rig()
        var held = true
        tracker.isHeld = { held }
        tracker.setArmed(true)
        pointer.set(true, true)
        tracker.pointerMoved()
        pointer.set(false, false)
        tracker.pointerMoved()
        await pause()
        #expect(tracker.isRevealed)
        held = false
        #expect(await eventually { !tracker.isRevealed })
    }

    @Test func disarmingIsSilent() {
        let (tracker, pointer, changes) = rig()
        pointer.set(true, true)
        tracker.pointerMoved()
        #expect(!tracker.isRevealed)
        tracker.setArmed(true)
        tracker.pointerMoved()
        #expect(tracker.isRevealed)
        tracker.setArmed(false)
        #expect(!tracker.isRevealed && changes() == 1)
    }
}
