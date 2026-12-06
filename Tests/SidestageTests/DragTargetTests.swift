import CoreGraphics
import SidestageCore
import Testing

@testable import Sidestage

/// Rule 11a: the geometry of a drag.
@Suite("DragTarget")
struct DragTargetTests {
    private typealias Slot = DragTarget.Slot

    /// A large item: a line of its own, 64 wide.
    private func large(_ key: String, _ y: CGFloat, height: CGFloat = 50) -> Slot {
        Slot(key: ItemKey(key), frame: CGRect(x: 0, y: y, width: 64, height: height))
    }

    /// A small item: the left or right half of a line, 24 high.
    private func small(_ key: String, _ y: CGFloat, right: Bool = false) -> Slot {
        Slot(key: ItemKey(key), frame: CGRect(x: right ? 32 : 0, y: y, width: 32, height: 24), isSmall: true)
    }

    private func move(_ x: CGFloat, _ y: CGFloat, _ slots: [Slot], dragged: String = "d") -> String? {
        DragTarget.move(pointer: CGPoint(x: x, y: y), dragged: ItemKey(dragged), slots: slots)
            .map { ($0.after ? "after " : "before ") + $0.anchor.rawValue }
    }

    @Test func downwardPastTheCentreOfAnItemBelow() {
        let slots = [large("d", 0), large("a", 50), large("b", 100)]
        #expect(move(30, 30, slots) == nil)
        #expect(move(30, 70, slots) == nil)
        #expect(move(30, 80, slots) == "after a")
        // A fast pointer passes several at once: the last one counts.
        #expect(move(30, 130, slots) == "after b")
    }

    @Test func upwardBeforeTheCentreOfAnItemAbove() {
        let slots = [large("a", 0), large("b", 50), large("d", 100)]
        #expect(move(30, 120, slots) == nil)
        #expect(move(30, 80, slots) == nil)
        #expect(move(30, 70, slots) == "before b")
        #expect(move(30, 10, slots) == "before a")
    }

    @Test func twoSmallItemsOnOneLineGoByLeftAndRight() {
        let leftOfIt = [small("s", 0), small("d", 0, right: true)]
        #expect(move(40, 10, leftOfIt) == nil)
        #expect(move(20, 10, leftOfIt) == nil)
        #expect(move(10, 10, leftOfIt) == "before s")
        let rightOfIt = [small("d", 0), small("s", 0, right: true)]
        #expect(move(40, 10, rightOfIt) == nil)
        #expect(move(50, 10, rightOfIt) == "after s")
    }

    @Test func aLargeItemGoesBetweenBeforeOrAfterAPair() {
        let slots = [large("d", 0), small("s1", 50), small("s2", 50, right: true)]
        // On their line: left of s1's middle nothing yet, in the middle between the two, right
        // of s2's middle after both.
        #expect(move(10, 55, slots) == nil)
        #expect(move(30, 55, slots) == "after s1")
        #expect(move(50, 55, slots) == "after s2")
        // Below their line: after both, wherever.
        #expect(move(10, 80, slots) == "after s2")
    }

    @Test func nothingFlipsBackAfterAMoveWhateverTheSizes() {
        // Large over a taller one.
        #expect(move(30, 61, [large("d", 0, height: 30), large("a", 30, height: 60)]) == "after a")
        #expect(move(30, 61, [large("a", 0, height: 60), large("d", 60, height: 30)]) == nil)
        // Large over a small one standing alone.
        #expect(move(20, 51, [large("d", 0), small("s", 50)]) == "after s")
        #expect(move(20, 51, [small("s", 0), large("d", 24)]) == nil)
        // Small into the line above, between its two.
        #expect(move(30, 10, [small("a", 0), small("b", 0, right: true), small("d", 24)]) == "before b")
        #expect(move(30, 10, [small("a", 0), small("d", 0, right: true), small("b", 24)]) == nil)
    }

    @Test func anItemThatIsNotInTheGroupGoesNowhere() {
        #expect(move(30, 80, [large("a", 0), large("b", 50)]) == nil)
        #expect(move(30, 80, []) == nil)
    }

    @Test func framesOfTheOrderShownRunInReadingOrder() {
        let column = [large("a", 0), large("b", 50), small("c", 100), small("e", 100, right: true), large("f", 124)]
        #expect(DragTarget.inReadingOrder(column.map(\.frame)))
        #expect(DragTarget.inReadingOrder([]))
        // Frames from the layout before a reorder: not usable.
        #expect(!DragTarget.inReadingOrder([large("b", 50), large("a", 0)].map(\.frame)))
        #expect(!DragTarget.inReadingOrder([small("e", 100, right: true), small("c", 100)].map(\.frame)))
    }
}
