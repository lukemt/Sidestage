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

    @Test func sectionGapFollowsTheSetting() {
        let a = item("a"), b = item("b")
        let together = measure(state(recent: [a, b])).height
        func separated(_ gap: Double, line: Bool = false) -> CGFloat {
            let s = state(pinned: [a], recent: [b])
            s.sectionSpacing = gap
            s.showsSectionDivider = line
            return measure(s).height
        }
        #expect(separated(0) == together)
        #expect(separated(12) == together + 12)
        #expect(separated(32) == together + 32)
        // The line sits inside the gap and takes no room of its own.
        #expect(separated(12, line: true) == together + 12)
    }

    @Test func pinnedGroupStartAddsOneGap() {
        let a = item("a", pinned: true)
        var b = item("b", pinned: true)
        let flat = measure(state(pinned: [a, b])).height
        b.startsGroup = true
        let grouped = state(pinned: [a, b])
        grouped.sectionSpacing = 10
        #expect(measure(grouped).height == flat + 10)
    }

    @Test func hiddenStripIsOnlyItsHandle() {
        let items = [item("a"), item("b"), item("c")]
        let shown = measure(state(recent: items))
        let hidden = state(recent: items)
        hidden.isCollapsed = true
        let handle = measure(hidden)
        #expect(handle.height < shown.height)
        #expect(handle.width < shown.width / 2)
    }

    @Test func iconGapFollowsTheSetting() {
        let items = [item("a"), item("b"), item("c")]
        let base = state(recent: items)
        base.itemSpacing = 0
        let tight = measure(base).height
        let wide = state(recent: items)
        wide.itemSpacing = 10
        // Three cells grow by 8 each, plus three spacings of 2 (the hide handle is a row too).
        #expect(measure(wide).height == tight + 30)
        let mid = state(recent: items)
        mid.itemSpacing = 4
        #expect(measure(mid).height == tight + 12)

        // With touching icons the active item still has room for its highlight.
        let active = state(recent: [item("a"), item("b", active: true), item("c")])
        active.itemSpacing = 0
        #expect(measure(active).height == tight + 8)
        // At the default gap the active item changes nothing.
        let activeWide = state(recent: [item("a"), item("b", active: true), item("c")])
        activeWide.itemSpacing = 10
        #expect(measure(activeWide).height == measure(wide).height)
    }

    @Test func looseItemsDoNotChangeTheStripSize() {
        let plain = state(recent: [item("a"), item("b")])
        let withLoose = state(recent: [item("a"), item("b")])
        withLoose.loose = [
            LooseItemViewModel(
                id: "loose:x", icon: NSImage(size: NSSize(width: 48, height: 48)),
                appName: "X", windowCount: 1)
        ]
        #expect(measure(withLoose) == measure(plain))
        withLoose.looseAtTop = true
        #expect(measure(withLoose) == measure(plain))
        #expect(!withLoose.isEmpty && !withLoose.stripIsEmpty)
        let onlyLoose = state()
        onlyLoose.loose = withLoose.loose
        #expect(onlyLoose.stripIsEmpty && !onlyLoose.isEmpty)
    }

    @Test func twoLayerPileLaysOut() {
        var two = item("a", multi: true)
        two.pileLayers = 2
        #expect(measure(state(recent: [two])) == measure(state(recent: [item("a", multi: true)])))
    }

    @Test func liveItemAddsOneCellAndAGap() {
        let a = item("a"), b = item("b")
        let together = state(recent: [a, b])
        together.sectionSpacing = 10
        let live = state(recent: [a])
        live.live = [b]
        live.sectionSpacing = 10
        #expect(measure(live).height == measure(together).height + 10)
        // Only live items: no gap.
        let onlyLive = state()
        onlyLive.live = [b]
        #expect(measure(onlyLive).height == measure(state(recent: [b])).height)
        #expect(!onlyLive.stripIsEmpty)
    }

    @Test func rowsKeepItemIdentityAcrossSections() {
        let a = item("a"), b = item("b"), c = item("c")
        let before = StripRow.rows(live: [], pinned: [a], recent: [b, c]).map(\.id)
        let after = StripRow.rows(live: [c], pinned: [a], recent: [b]).map(\.id)
        #expect(before == ["app:a", "gap.recent", "app:b", "app:c"])
        #expect(after == ["app:c", "gap.live", "app:a", "gap.recent", "app:b"])
    }

    @Test func statusLooksLayOutWithoutChangingTheSize() {
        var looked = item("a")
        looked.looks = [StatusLook(badge: .symbol("mic.fill", .green), effect: .pulse)]
        var multi = item("m", icons: 2)
        multi.looks = [nil, StatusLook(badge: .count(3))]
        #expect(measure(state(recent: [looked, multi])) == measure(state(recent: [item("a"), item("m", icons: 2)])))
    }
}
