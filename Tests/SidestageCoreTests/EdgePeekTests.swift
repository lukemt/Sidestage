import Testing
@testable import SidestageCore

@Suite("EdgePeek")
struct EdgePeekTests {
    @Test func touchingTheEdgeRevealsAtOnce() {
        #expect(EdgePeek.hidden.moved(onEdge: true, inBand: true, instant: true) == .peeking)
        #expect(EdgePeek.hidden.moved(onEdge: false, inBand: true, instant: true) == .hidden)
        #expect(EdgePeek.peeking.isRevealed && !EdgePeek.hidden.isRevealed)
    }

    @Test func aDelayedRevealEndsWhenThePointerLeavesTheEdge() {
        let pending = EdgePeek.hidden.moved(onEdge: true, inBand: true, instant: false)
        #expect(pending == .revealPending && !pending.isRevealed)
        #expect(pending.moved(onEdge: true, inBand: true, instant: false) == .revealPending)
        #expect(pending.moved(onEdge: false, inBand: true, instant: false) == .hidden)
        #expect(pending.elapsed(onEdge: true, inBand: true, held: false) == .peeking)
        #expect(pending.elapsed(onEdge: false, inBand: true, held: false) == .hidden)
    }

    @Test func leavingTheBandHidesAfterTheDelay() {
        #expect(EdgePeek.peeking.moved(onEdge: false, inBand: true, instant: true) == .peeking)
        let leaving = EdgePeek.peeking.moved(onEdge: false, inBand: false, instant: true)
        #expect(leaving == .hidePending && leaving.isRevealed)
        #expect(leaving.elapsed(onEdge: false, inBand: false, held: false) == .hidden)
    }

    @Test func reenteringCancelsTheHide() {
        #expect(EdgePeek.hidePending.moved(onEdge: false, inBand: true, instant: true) == .peeking)
        // Back over the strip itself no move arrives; the pointer read at the end counts.
        #expect(EdgePeek.hidePending.elapsed(onEdge: false, inBand: true, held: false) == .peeking)
    }

    @Test func aHeldStripStaysOut() {
        #expect(EdgePeek.hidePending.elapsed(onEdge: false, inBand: false, held: true) == .hidePending)
    }
}
