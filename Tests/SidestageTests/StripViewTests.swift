import Testing
import AppKit
import SwiftUI
import SidestageCore
@testable import Sidestage

@Suite("StripViewLayout")
@MainActor
struct StripViewLayout {
    private func item(_ id: String, pinned: Bool = false, active: Bool = false,
                      multi: Bool = false, icons: Int = 1) -> StripItemViewModel {
        let images = (0..<icons).map { _ in NSImage(size: NSSize(width: 48, height: 48)) }
        return StripItemViewModel(
            id: "app:\(id)",
            key: ItemKey(id),
            icons: images,
            appNames: (0..<icons).map { "App \($0)" },
            isActive: active,
            hasMultiWindowLook: multi,
            isPinned: pinned,
            canMoveUp: false,
            canMoveDown: false
        )
    }

    private func state(iconSize: Double = 48, pinned: [StripItemViewModel] = [],
                       recent: [StripItemViewModel] = [], warning: Bool = false) -> StripViewState {
        let s = StripViewState()
        s.iconSize = iconSize
        s.pinned = pinned
        s.recent = recent
        s.showsPermissionWarning = warning
        return s
    }

    /// Ideal size of the strip, measured after a layout pass in a host view.
    private func measure(_ s: StripViewState) -> NSSize {
        let host = NSHostingView(rootView: StripRootView(state: s))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 1000)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    @Test(arguments: [32.0, 48.0, 64.0])
    func widthIsIconSizePlusSixteen(iconSize: Double) {
        let s = state(iconSize: iconSize, recent: [item("a"), item("b")])
        #expect(measure(s).width == CGFloat(iconSize) + 16)
    }

    @Test func heightGrowsWithItemCount() {
        let one = measure(state(recent: [item("a")])).height
        let three = measure(state(recent: [item("a"), item("b"), item("c")])).height
        #expect(three > one)
    }

    @Test func heightWithWarningExceedsHeightWithout() {
        let items = [item("a"), item("b")]
        let without = measure(state(recent: items)).height
        let with = measure(state(recent: items, warning: true)).height
        #expect(with > without)
    }

    @Test func pinnedAndRecentDividerAddsHeight() {
        let a = item("a"), b = item("b")
        let separated = measure(state(pinned: [a], recent: [b])).height
        let together = measure(state(recent: [a, b])).height
        #expect(separated > together)
    }

    @Test func emptyStateDoesNotCrash() {
        let size = measure(state())
        #expect(size.width == CGFloat(48) + 16)
        #expect(size.height >= 0)
    }

    @Test func multiAppAndMultiWindowItemsLayOut() {
        let s = state(pinned: [item("p", pinned: true, active: true, multi: true, icons: 3)],
                      recent: [item("r", multi: true, icons: 2), item("q", icons: 1)])
        let size = measure(s)
        #expect(size.width == CGFloat(48) + 16)
        #expect(size.height > 0)
    }
}
