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
        #expect(s.maxRecent == 3)
        #expect(s.showOtherSpaces)
        #expect(s.multiWindowClick == .automatic)
        #expect(s.iconSize == 48)
        #expect(s.background == .glass)
        #expect(s.itemSpacing == 2)
        #expect(s.sectionSpacing == 24)
        #expect(!s.showSectionDivider)
        #expect(s.otherSpaceOpacity == 0.75)
        #expect(!s.showSpaceNumbers)
        #expect(s.showLooseWindows)
        #expect(s.looseWindowsPosition == .top)
        #expect(!s.launchAtLogin)
        #expect(s.pinnedRanks.isEmpty)
    }


    @Test func malformedFieldFallsBack() throws {
        let s = try decode(#"{"maxRecent":"many","iconSize":64}"#)
        #expect(s.maxRecent == SidestageSettings.defaultMaxRecent)
        #expect(s.iconSize == 64)
    }

    @Test func malformedPinEntryOnlyLosesThatEntry() throws {
        let s = try decode(#"{"pinnedRanks":[{"key":"a","rank":1},{"key":"b"},{"key":"c","rank":2}]}"#)
        #expect(s.pinnedRanks.map(\.key) == [ItemKey("a"), ItemKey("c")])
    }

    @Test func pinnedRanksAreNormalizedOnDecode() throws {
        let s = try decode(#"{"pinnedRanks":[{"key":"b+a","rank":1},{"key":"a+b","rank":2},{"key":"z","rank":0.5}]}"#)
        #expect(s.pinnedRanks.map(\.key) == [ItemKey("z"), ItemKey(appIDs: ["a", "b"])])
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
        #expect(out.strip.isEmpty)
        #expect(engine.recency.stamps.isEmpty)
        for item in out.items {
            _ = ClickResolver.resolve(item, snapshot: s, mode: .automatic)
        }
    }

    @Test func unknownEnumFallsBackOnlyForThatField() throws {
        let s = try decode(#"{"multiWindowClick":"nope","maxRecent":9,"background":"plain"}"#)
        #expect(s.multiWindowClick == .automatic)
        #expect(s.maxRecent == 9)
        #expect(s.background == .plain)
    }

    @Test func fullRoundTripAndOldKeysAreIgnored() throws {
        let original = SidestageSettings(
            maxRecent: 3, showOtherSpaces: false, multiWindowClick: .windowList,
            iconSize: 40, background: .none, launchAtLogin: true,
            pinnedRanks: [PinnedRank(key: ItemKey("a"), rank: 1)])
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == original)
        // Settings written by earlier versions still load.
        let old = try decode(#"{"pinnedFilter":"allSpaces","pileMaxIcons":2,"maxRecent":7}"#)
        #expect(old.maxRecent == 7 && old.showOtherSpaces)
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
        #expect(SidestageSettings.default.otherSpaceOpacity == 0.75)
        #expect(!SidestageSettings.default.showSpaceNumbers)
        var s = SidestageSettings(otherSpaceOpacity: 0.85, showSpaceNumbers: true)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        s.otherSpaceOpacity = 5
        #expect(s.effectiveOtherSpaceOpacity == 1)
        s.otherSpaceOpacity = 0
        #expect(s.effectiveOtherSpaceOpacity == 0.2)
        s.otherSpaceOpacity = .infinity
        #expect(s.effectiveOtherSpaceOpacity == 0.75)
        let bad = try decode(#"{"otherSpaceOpacity":"faint","showSpaceNumbers":"no"}"#)
        #expect(bad.otherSpaceOpacity == 0.75 && !bad.showSpaceNumbers)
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
        #expect(SidestageSettings.default.looseWindowsPosition == .top)
        let s = SidestageSettings(showLooseWindows: false, looseWindowsPosition: .bottom)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(SidestageSettings.self, from: data) == s)
        let bad = try decode(#"{"looseWindowsPosition":"left","showLooseWindows":false}"#)
        #expect(bad.looseWindowsPosition == .top && !bad.showLooseWindows)
    }
}
