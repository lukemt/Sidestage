import CoreGraphics
import SidestageCore

/// Rule 11a: where a dragged item goes. Geometry only; all frames are in the strip's
/// coordinate space (`StripLayout.coordinateSpaceName`, y grows downward).
enum DragTarget {
    /// The items of one key in a group, as drawn: an app item with the full-screen windows
    /// that follow it.
    struct Slot: Equatable {
        var key: ItemKey
        var frame: CGRect
        /// A single small item: half a line, so it can stand beside another.
        var isSmall = false
    }

    /// The slot the dragged one moves next to, and on which side; nil while it stays.
    ///
    /// `slots` is the dragged item's group in the order drawn, the dragged one included (its
    /// frame is the gap it left). A slot above the gap takes the dragged item before it once
    /// the pointer is before its centre, a slot below takes it after it once the pointer is past
    /// its centre. After the move that condition no longer holds for the same slot, so nothing
    /// flips back and forth, whatever the sizes.
    static func move(pointer: CGPoint, dragged: ItemKey, slots: [Slot]) -> (anchor: ItemKey, after: Bool)? {
        guard let own = slots.firstIndex(where: { $0.key == dragged }) else { return nil }
        if let slot = slots[..<own].first(where: { isBefore(pointer, $0) }) {
            return (slot.key, false)
        }
        if let slot = slots[(own + 1)...].last(where: { !isBefore(pointer, $0) }) {
            return (slot.key, true)
        }
        return nil
    }

    /// The pointer is before the centre of `slot` in reading order. A large item is a line of
    /// its own: above or below its middle. A small one shares its line: on the line, left or
    /// right of its middle decides.
    static func isBefore(_ pointer: CGPoint, _ slot: Slot) -> Bool {
        guard slot.isSmall else { return pointer.y < slot.frame.midY }
        if pointer.y < slot.frame.minY { return true }
        if pointer.y > slot.frame.maxY { return false }
        return pointer.x < slot.frame.midX
    }

    /// `frames` (one per item, in the order drawn) run top to bottom, and left to right on a
    /// line. False while the views have not been laid out for the current order yet: frames
    /// from the layout before would point at the wrong neighbours.
    static func inReadingOrder(_ frames: [CGRect]) -> Bool {
        zip(frames, frames.dropFirst()).allSatisfy { a, b in
            b.minY >= a.maxY - 1 || (abs(a.minY - b.minY) < 1 && a.minX < b.minX)
        }
    }
}
