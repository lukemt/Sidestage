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
            pin: pinned ? .small : nil
        )
    }

    private func state(iconSize: Double = 48, items: [StripItemViewModel] = [],
                       warning: Bool = false) -> StripViewState {
        let s = StripViewState()
        s.iconSize = iconSize
        s.items = items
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
        let s = state(iconSize: iconSize, items: [item("a"), item("b")])
        #expect(measure(s).width == CGFloat(iconSize) + 16)
    }

    @Test func heightGrowsWithItemCount() {
        let one = measure(state(items: [item("a")])).height
        let three = measure(state(items: [item("a"), item("b"), item("c")])).height
        #expect(three > one)
    }

    @Test func heightWithWarningExceedsHeightWithout() {
        let items = [item("a"), item("b")]
        let without = measure(state(items: items)).height
        let with = measure(state(items: items, warning: true)).height
        #expect(with > without)
    }

    @Test func emptyStateDoesNotCrash() {
        let size = measure(state())
        #expect(size.width == CGFloat(48) + 16)
        #expect(size.height >= 0)
    }

    @Test func multiAppAndMultiWindowItemsLayOut() {
        let s = state(items: [item("p", pinned: true, active: true, multi: true, icons: 3),
                               item("r", multi: true, icons: 2), item("q", icons: 1)])
        let size = measure(s)
        #expect(size.width == CGFloat(48) + 16)
        #expect(size.height > 0)
    }

    @Test func sectionGapFollowsTheSetting() {
        let a = item("a"), b = item("b")
        var second = b
        second.startsGroup = true
        let together = measure(state(items: [a, b])).height
        func separated(_ gap: Double, line: Bool = false) -> CGFloat {
            let s = state(items: [a, second])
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
        let flat = measure(state(items: [a, b])).height
        b.startsGroup = true
        let grouped = state(items: [a, b])
        grouped.sectionSpacing = 10
        #expect(measure(grouped).height == flat + 10)
    }

    @Test func hiddenStripIsOnlyItsHandle() {
        let items = [item("a"), item("b"), item("c")]
        let shown = measure(state(items: items))
        let hidden = state(items: items)
        hidden.isCollapsed = true
        let handle = measure(hidden)
        #expect(handle.height < shown.height)
        #expect(handle.width < shown.width / 2)
    }

    @Test(arguments: [StripEdge.top, .bottom])
    func aHorizontalStripIsTheColumnTurned(edge: StripEdge) {
        func measured(_ items: [StripItemViewModel], edge: StripEdge, gap: Double = 24) -> NSSize {
            let s = state(items: items)
            s.edge = edge
            s.sectionSpacing = gap
            return measure(s)
        }
        var grouped = item("c")
        grouped.startsGroup = true
        var small1 = item("s1"), small2 = item("s2"), small3 = item("s3")
        small1.isSmall = true
        small2.isSmall = true
        small3.isSmall = true
        let sets: [[StripItemViewModel]] = [
            [item("a")], [item("a"), item("b", active: true), grouped],
            [item("a"), small1, small2, small3],
        ]
        for items in sets {
            let column = measured(items, edge: .left)
            let row = measured(items, edge: edge)
            // As thick as the column is wide, as long as it is high.
            #expect(row.height == column.width)
            #expect(row.width == column.height)
        }
        // Two small items share a line also in a row: the second adds nothing to its length.
        #expect(measured([item("a"), small1, small2], edge: edge).width
            == measured([item("a"), small1], edge: edge).width)
    }

    @Test func aHiddenStripWithoutTabDrawsNothing() {
        let hidden = state(items: [item("a"), item("b")])
        hidden.isCollapsed = true
        hidden.showsEdgeTab = false
        #expect(measure(hidden) == .zero)
    }

    @Test func aPeekingStripIsTheWholeStrip() {
        let items = [item("a"), item("b"), item("c")]
        let peeking = state(items: items)
        peeking.isPeeking = true
        #expect(measure(peeking) == measure(state(items: items)))
    }

    @Test func iconGapFollowsTheSetting() {
        let items = [item("a"), item("b"), item("c")]
        let base = state(items: items)
        base.itemSpacing = 0
        let tight = measure(base).height
        let wide = state(items: items)
        wide.itemSpacing = 10
        // Three cells grow by 8 each, plus three spacings of 2 (the hide handle is a row too).
        #expect(measure(wide).height == tight + 30)
        let mid = state(items: items)
        mid.itemSpacing = 4
        #expect(measure(mid).height == tight + 12)

        // With touching icons the active item still has room for its highlight.
        let active = state(items: [item("a"), item("b", active: true), item("c")])
        active.itemSpacing = 0
        #expect(measure(active).height == tight + 8)
        // At the default gap the active item changes nothing.
        let activeWide = state(items: [item("a"), item("b", active: true), item("c")])
        activeWide.itemSpacing = 10
        #expect(measure(activeWide).height == measure(wide).height)
    }

    @Test func looseItemsDoNotChangeTheStripSize() {
        let plain = state(items: [item("a"), item("b")])
        let withLoose = state(items: [item("a"), item("b")])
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
        #expect(measure(state(items: [two])) == measure(state(items: [item("a", multi: true)])))
    }

    @Test func liveItemAddsOneCellAndAGap() {
        let a = item("a"), b = item("b")
        let together = state(items: [a, b])
        together.sectionSpacing = 10
        let live = state(items: [a])
        live.live = [b]
        live.sectionSpacing = 10
        #expect(measure(live).height == measure(together).height + 10)
        // Only live items: no gap.
        let onlyLive = state()
        onlyLive.live = [b]
        #expect(measure(onlyLive).height == measure(state(items: [b])).height)
        #expect(!onlyLive.stripIsEmpty)
    }

    @Test func rowsKeepItemIdentityAcrossSections() {
        let a = item("a"), c = item("c")
        var b = item("b")
        b.startsGroup = true
        let before = StripRow.rows(live: [], items: [a, b, c]).map(\.id)
        let after = StripRow.rows(live: [c], items: [a, b]).map(\.id)
        #expect(before == ["app:a", "gap.app:b", "app:b", "app:c"])
        #expect(after == ["app:c", "gap.live", "app:a", "gap.app:b", "app:b"])
    }

    @Test func statusLooksLayOutWithoutChangingTheSize() {
        var looked = item("a")
        looked.looks = [StatusLook(badge: .symbol("mic.fill", .green), effect: .pulse)]
        var multi = item("m", icons: 2)
        multi.looks = [nil, StatusLook(badge: .count(3))]
        #expect(measure(state(items: [looked, multi])) == measure(state(items: [item("a"), item("m", icons: 2)])))
    }
}
