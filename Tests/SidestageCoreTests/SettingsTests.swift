import Foundation
import Testing
@testable import SidestageCore

@Suite struct SettingsTests {
    private func decode(_ json: String) throws -> SidestageSettings {
        try JSONDecoder().decode(SidestageSettings.self, from: Data(json.utf8))
    }

    @Test func missingKeysTakeDefaults() throws {
        #expect(try decode("{}") == SidestageSettings.default)
    }

    /// What a first launch without a settings file shows.
    @Test func defaultValues() throws {
        let s = try decode("{}")
        #expect(!s.groupByDesktop)
        #expect(s.largeCount == 6 && s.smallCount == 6)
        #expect(s.multiWindowClick == .automatic)
        #expect(s.iconSize == 48)
        #expect(s.background == .glass)
        #expect(s.itemSpacing == 2)
        #expect(s.sectionSpacing == 24)
        #expect(!s.showSectionDivider)
        #expect(s.otherSpaceOpacity == 1)
        #expect(!s.showSpaceNumbers)
        #expect(s.showLooseWindows)
        #expect(s.looseWindowsPosition == .top)
        #expect(s.detectCalls)
        #expect(s.detectSound)
        #expect(!s.callsAtTop)
        #expect(s.detectScreenSharing)
        #expect(s.micIgnoredApps.isEmpty)
        #expect(s.apiEnabled)
        #expect(s.apiPort == 47600)
        #expect(s.apiAllowedOrigins.isEmpty)
        #expect(s.order.isEmpty && s.pins.isEmpty)
        #expect(s.hideInFullScreen)
        #expect(s.revealDelay == 0)
        #expect(s.stripPosition == .automatic)
    }

    @Test func peekSettingsRoundTripAndClamp() throws {
        var s = SidestageSettings(hideInFullScreen: false, revealDelay: 0.15)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        #expect(s.effectiveRevealDelay == 0.15)
        s.revealDelay = 3
        #expect(s.effectiveRevealDelay == 0.5)
        s.revealDelay = -1
        #expect(s.effectiveRevealDelay == 0)
        s.revealDelay = .nan
        #expect(s.effectiveRevealDelay == 0)
    }

    @Test func statusSettingsRoundTripClampAndFallBack() throws {
        var s = SidestageSettings(
            detectCalls: false, detectSound: false, callsAtTop: false, detectScreenSharing: false, micIgnoredApps: ["us.zoom.xos"], apiEnabled: false, apiPort: 50000,
            apiAllowedOrigins: ["https://village.example"])
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        #expect(s.effectiveAPIPort == 50000)
        s.apiPort = 80
        #expect(s.effectiveAPIPort == 47600)
        s.apiPort = 70000
        #expect(s.effectiveAPIPort == 47600)
        s.apiPort = 1024
        #expect(s.effectiveAPIPort == 1024)
        // Settings written before these fields existed.
        let old = try decode(#"{"largeCount":5,"showLooseWindows":false}"#)
        #expect(old.detectSound)
        #expect(!old.callsAtTop)
        #expect(old.detectScreenSharing)
        #expect(old.largeCount == 5 && old.detectCalls && old.apiEnabled && old.apiPort == 47600)
        #expect(old.micIgnoredApps.isEmpty && old.apiAllowedOrigins.isEmpty)
        let bad = try decode(#"{"apiPort":"high","micIgnoredApps":"Discord","detectCalls":1,"apiAllowedOrigins":[3]}"#)
        #expect(bad.apiPort == 47600 && bad.micIgnoredApps.isEmpty)
        #expect(bad.detectCalls && bad.apiAllowedOrigins.isEmpty)
    }


    @Test func malformedFieldFallsBack() throws {
        let s = try decode(#"{"largeCount":"many","iconSize":64}"#)
        #expect(s.largeCount == SidestageSettings.defaultLargeCount)
        #expect(s.iconSize == 64)
    }

    @Test func malformedOldPinEntryOnlyLosesThatEntry() throws {
        let s = try decode(#"{"pinnedRanks":[{"key":"a","rank":1},{"key":"b"},{"key":"c","rank":2}]}"#)
        #expect(s.order == [ItemKey("a"), ItemKey("c")])
        #expect(s.pins == [ItemKey("a"): .small, ItemKey("c"): .small])
    }

    @Test func oldPinnedKeysAreNormalizedOnDecode() throws {
        let s = try decode(#"{"pinnedRanks":[{"key":"b+a","rank":1},{"key":"a+b","rank":2},{"key":"z","rank":0.5}]}"#)
        #expect(s.order == [ItemKey("z"), ItemKey(appIDs: ["a", "b"])])
    }


    @Test func itemKeyRawValueNormalizes() {
        #expect(ItemKey(rawValue: "b+a+a").rawValue == "a+b")
        #expect(ItemKey(rawValue: "b+a+a") == ItemKey(appIDs: ["a", "b"]))
    }

    @Test func chooserLabelFallbacks() {
        func w(_ kind: SpaceKind, idx: Int?, title: String?) -> WindowInfo {
            WindowInfo(id: 1, appID: "a", appName: "App", spaceID: 5, spaceKind: kind, order: 0,
                       spaceIndex: idx, title: title)
        }
        #expect(w(.user, idx: 2, title: "Doc").chooserLabel == "Doc")
        #expect(w(.user, idx: 2, title: " ").chooserLabel == "App — Desktop 2")
        #expect(w(.fullscreen, idx: nil, title: nil).chooserLabel == "App — Full screen")
        #expect(w(.user, idx: nil, title: nil).chooserLabel == "App")
    }

    @Test func builderAndResolverTolerateFullScreenSnapshot() {
        let s = SystemSnapshot(
            currentSpaceID: 7, currentSpaceIsFullScreen: true,
            windows: [WindowInfo(id: 1, appID: "a", appName: "a", spaceID: 7, spaceKind: .fullscreen, order: 0)],
            activeStage: [1])
        var engine = StripEngine()
        let out = engine.update(snapshot: s, settings: .default)
        // Rule 13: the full-screen window's own item.
        #expect(out.strip.items.map(\.id) == ["fullscreen:1"])
        // Shown now, so used now (rule 18).
        #expect(engine.recency.stamps == [PlacedKey(key: ItemKey("a"), space: 7): 1])
        for item in out.items {
            _ = ClickResolver.resolve(item, snapshot: s, mode: .automatic)
        }
    }

    @Test func unknownEnumFallsBackOnlyForThatField() throws {
        let s = try decode(
            #"{"multiWindowClick":"nope","largeCount":9,"background":"plain","stripPosition":"middle"}"#)
        #expect(s.multiWindowClick == .automatic)
        #expect(s.stripPosition == .automatic)
        #expect(try decode(#"{"stripPosition":"right"}"#).stripPosition == .right)
        #expect(s.largeCount == 9)
        #expect(s.background == .plain)
    }

    @Test func fullRoundTripAndOldKeysAreIgnored() throws {
        let original = SidestageSettings(
            multiWindowClick: .windowList, iconSize: 40, background: .none,
            groupByDesktop: true, largeCount: 3, order: [ItemKey("a")], pins: [ItemKey("a"): .large])
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == original)
        // Settings written by earlier versions still load.
        let old = try decode(
            #"{"pinnedFilter":"allSpaces","pileMaxIcons":2,"maxRecent":7,"shrinkIdlePins":true,"idleRank":4}"#)
        #expect(old == SidestageSettings.default)
    }

    @Test func sectionGapSettingsRoundTripAndClamp() throws {
        #expect(SidestageSettings.default.sectionSpacing == SidestageSettings.defaultSectionSpacing)
        #expect(SidestageSettings.default.showSectionDivider == false)
        var s = SidestageSettings(sectionSpacing: 20, showSectionDivider: true)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        s.sectionSpacing = 500
        #expect(s.effectiveSectionSpacing == 32)
        s.sectionSpacing = -3
        #expect(s.effectiveSectionSpacing == 0)
        s.sectionSpacing = .nan
        #expect(s.effectiveSectionSpacing == SidestageSettings.defaultSectionSpacing)
        let bad = try decode(#"{"sectionSpacing":"wide","showSectionDivider":3}"#)
        #expect(bad.sectionSpacing == SidestageSettings.defaultSectionSpacing)
        #expect(bad.showSectionDivider == false)
    }

    @Test func otherSpaceLookSettingsRoundTripAndClamp() throws {
        #expect(SidestageSettings.default.otherSpaceOpacity == 1)
        #expect(!SidestageSettings.default.showSpaceNumbers)
        var s = SidestageSettings(otherSpaceOpacity: 0.85, showSpaceNumbers: true)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        s.otherSpaceOpacity = 5
        #expect(s.effectiveOtherSpaceOpacity == 1)
        s.otherSpaceOpacity = 0
        #expect(s.effectiveOtherSpaceOpacity == 0.2)
        s.otherSpaceOpacity = .infinity
        #expect(s.effectiveOtherSpaceOpacity == 1)
        let bad = try decode(#"{"otherSpaceOpacity":"faint","showSpaceNumbers":"no"}"#)
        #expect(bad.otherSpaceOpacity == 1 && !bad.showSpaceNumbers)
    }

    @Test func itemSpacingRoundTripAndClamp() throws {
        #expect(SidestageSettings.default.itemSpacing == 2)
        var s = SidestageSettings(itemSpacing: 9)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        s.itemSpacing = 99
        #expect(s.effectiveItemSpacing == 24)
        s.itemSpacing = -1
        #expect(s.effectiveItemSpacing == 0)
        #expect(try decode(#"{"itemSpacing":"x"}"#).itemSpacing == 2)
    }

    @Test func looseWindowSettingsRoundTripAndDefault() throws {
        #expect(SidestageSettings.default.showLooseWindows)
        #expect(SidestageSettings.default.showFullScreenWindows)
        #expect(try !decode(#"{"showFullScreenWindows":false}"#).showFullScreenWindows)
        #expect(SidestageSettings.default.stripAboveWindows)
        #expect(try !decode(#"{"stripAboveWindows":false}"#).stripAboveWindows)
        #expect(SidestageSettings.default.looseWindowsPosition == .top)
        let s = SidestageSettings(showLooseWindows: false, looseWindowsPosition: .bottom)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        let bad = try decode(#"{"looseWindowsPosition":"left","showLooseWindows":false}"#)
        #expect(bad.looseWindowsPosition == .top && !bad.showLooseWindows)
    }

    // MARK: Fixed order (rule 11) and its migration

    @Test func fixedOrderDefaultsAndClamp() throws {
        let d = SidestageSettings.default
        #expect(!d.groupByDesktop && d.largeCount == 6 && d.smallCount == 6)
        #expect(d.order.isEmpty && d.pins.isEmpty && !d.orderSeeded)
        var s = SidestageSettings(largeCount: 99, smallCount: -1)
        #expect(s.effectiveLargeCount == 30 && s.effectiveSmallCount == 0)
        s.largeCount = 0
        #expect(s.effectiveLargeCount == 1)
    }

    @Test func fixedOrderRoundTrips() throws {
        let s = SidestageSettings(
            groupByDesktop: true, largeCount: 3, smallCount: 4,
            order: [ItemKey("b"), ItemKey(appIDs: ["c", "a"])], orderSeeded: true,
            pins: [ItemKey("b"): .large, ItemKey(appIDs: ["c", "a"]): .small])
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        // The pins are a plain JSON object of key and level.
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["pins"] as? [String: String] == ["b": "large", "a+c": "small"])
    }

    @Test func oldPinnedRanksBecomeOrderAndSmallPins() throws {
        let s = try decode(
            #"{"pinnedRanks":[{"key":"b","rank":2},{"key":"a","rank":1},{"key":"c","rank":3}]}"#)
        #expect(s.order == [ItemKey("a"), ItemKey("b"), ItemKey("c")])
        #expect(s.pins == [ItemKey("a"): .small, ItemKey("b"): .small, ItemKey("c"): .small])
        // The Dock's apps are still to come.
        #expect(!s.orderSeeded)
    }

    @Test func oldFullSizePinsBecomeLarge() throws {
        let s = try decode(
            #"{"pinnedRanks":[{"key":"a","rank":1},{"key":"b","rank":2}],"fullSizePins":["b","notPinned"]}"#)
        #expect(s.pins == [ItemKey("a"): .small, ItemKey("b"): .large])
    }

    @Test func showOtherSpacesBecomesGroupByDesktopOnlyWhenTheNewKeyIsAbsent() throws {
        #expect(try decode(#"{"showOtherSpaces":true}"#).groupByDesktop)
        #expect(try !decode(#"{"showOtherSpaces":false}"#).groupByDesktop)
        #expect(try !decode(#"{}"#).groupByDesktop)
        #expect(try !decode(#"{"showOtherSpaces":true,"groupByDesktop":false}"#).groupByDesktop)
    }

    @Test func newKeysWinOverOldOnes() throws {
        let s = try decode(
            #"{"pinnedRanks":[{"key":"a","rank":1}],"order":["x","a"],"pins":{"x":"large"}}"#)
        #expect(s.order == [ItemKey("x"), ItemKey("a")])
        #expect(s.pins == [ItemKey("x"): .large])
    }

    @Test func storedOrderIsNormalizedAndABadPinLosesOnlyItself() throws {
        let s = try decode(#"{"order":["b","pid:9","b","a"],"pins":{"a":"huge","b":"small"}}"#)
        #expect(s.order == [ItemKey("b"), ItemKey("a")])
        #expect(s.pins == [ItemKey("b"): .small])
    }
}
