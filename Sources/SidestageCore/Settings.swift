// User settings (DESIGN.md "Settings"). Persisted as JSON by the app.

/// Click behaviour for items with the multi-window look (rule 15).
public enum MultiWindowClick: String, Sendable, Hashable, Codable, CaseIterable {
    /// Native App Exposé, unless the app has a full-screen window that has no item of its own
    /// (rule 18 off) — then the own window list.
    case automatic
    /// Always the own window list (all windows of the app on every Space).
    case windowList
    /// Activate the most recent stage; a click while active opens the chooser.
    case activateThenChoose
}

/// Strip background style.
public enum StripBackground: String, Sendable, Hashable, Codable, CaseIterable {
    case glass
    case plain
    case none
}

/// Where the loose windows (rule 17) sit relative to the strip.
public enum LooseWindowsPosition: String, Sendable, Hashable, Codable, CaseIterable {
    case top
    case bottom
}

/// Fractional rank of one pinned item key (rule 11). Lower rank = higher in the strip.
/// Invariant (maintained by `RankStore`): `rank` is finite; keys are unique within a list.
public struct PinnedRank: Sendable, Hashable, Codable {
    public var key: ItemKey
    public var rank: Double

    public init(key: ItemKey, rank: Double) {
        self.key = key
        self.rank = rank
    }
}

/// All user settings.
///
/// Decoding is tolerant: any missing key takes its default, so adding settings later never
/// breaks stored JSON. Unknown enum raw values fail decoding of that field only and fall back
/// to the default.
public struct SidestageSettings: Sendable, Hashable, Codable {
    /// Cap of each desktop's recency tail (rule 10). Values below 0 are treated as 0 by the core.
    public var maxRecent: Int
    /// Rule 12: also show apps whose windows are all on other Spaces.
    public var showOtherSpaces: Bool
    public var multiWindowClick: MultiWindowClick
    /// Icon edge length in points.
    public var iconSize: Double
    public var background: StripBackground
    /// Distance in points between the icon squares of neighbouring items (0 = touching).
    public var itemSpacing: Double
    /// Height in points of the gap between sections (pinned Space groups, pinned / recent).
    public var sectionSpacing: Double
    /// Draw a thin line inside each section gap.
    public var showSectionDivider: Bool
    /// Opacity of items whose windows are all on other Spaces (1 = like every other item).
    public var otherSpaceOpacity: Double
    /// Show the desktop-number badge on items from other Spaces.
    public var showSpaceNumbers: Bool
    /// Rule 17: show windows of apps that have no stage (menu-bar apps and the like).
    public var showLooseWindows: Bool
    public var looseWindowsPosition: LooseWindowsPosition
    /// Rule 18: show each full-screen window as an item of its own.
    public var showFullScreenWindows: Bool
    /// The strip floats above app windows (on) or sits just above the desktop, beneath every
    /// window (off). Without Stage Manager windows would cover it otherwise.
    public var stripAboveWindows: Bool
    public var launchAtLogin: Bool
    /// Rule 25: an app holding the microphone gets a `call` status.
    public var detectCalls: Bool
    /// Rule 25: an app playing sound gets a `sound` status.
    public var detectSound: Bool
    /// Rule 25: an app in a call moves to the live section; off, it stays in place and is kept.
    public var callsAtTop: Bool
    /// Rule 28: the strip is tinted and announcements stay small while the screen is shared.
    public var detectScreenSharing: Bool
    /// Rule 25: apps the microphone and sound detectors leave alone.
    public var micIgnoredApps: [AppID]
    /// Listen for statuses and announcements on the local HTTP API.
    public var apiEnabled: Bool
    /// Port of the local HTTP API on 127.0.0.1; read through `effectiveAPIPort`.
    public var apiPort: Int
    /// Values of the `Origin` header the API accepts (browser callers); empty = none.
    public var apiAllowedOrigins: [String]
    /// Pinned item ranks; wrap in `RankStore(ranks:)` to read or edit the pinned order.
    public var pinnedRanks: [PinnedRank]
    /// Rule 9a: idle pinned items next to each other shrink to half-size icons, two per row.
    public var shrinkIdlePins: Bool
    /// Rule 9a: a pinned item is idle from this place in the recency order on (0-based rank,
    /// so 5 = not among the 5 most recently used); read through `effectiveIdleRank`.
    public var idleRank: Int
    /// Rule 9a: pinned items that never shrink.
    public var fullSizePins: [ItemKey]

    public static let defaultMaxRecent = 3
    public static let defaultIconSize: Double = 48
    public static let defaultItemSpacing: Double = 2
    public static let itemSpacingRange: ClosedRange<Double> = 0...24
    public static let defaultSectionSpacing: Double = 24
    public static let sectionSpacingRange: ClosedRange<Double> = 0...32
    public static let defaultOtherSpaceOpacity: Double = 0.75
    public static let otherSpaceOpacityRange: ClosedRange<Double> = 0.2...1
    public static let defaultAPIPort = 47600
    public static let apiPortRange: ClosedRange<Int> = 1024...65535
    public static let defaultIdleRank = 5
    public static let idleRankRange: ClosedRange<Int> = 2...20

    public init(
        maxRecent: Int = SidestageSettings.defaultMaxRecent,
        showOtherSpaces: Bool = true,
        multiWindowClick: MultiWindowClick = .automatic,
        iconSize: Double = SidestageSettings.defaultIconSize,
        background: StripBackground = .glass,
        itemSpacing: Double = SidestageSettings.defaultItemSpacing,
        sectionSpacing: Double = SidestageSettings.defaultSectionSpacing,
        showSectionDivider: Bool = false,
        otherSpaceOpacity: Double = SidestageSettings.defaultOtherSpaceOpacity,
        showSpaceNumbers: Bool = false,
        showLooseWindows: Bool = true,
        looseWindowsPosition: LooseWindowsPosition = .top,
        showFullScreenWindows: Bool = true,
        stripAboveWindows: Bool = true,
        launchAtLogin: Bool = false,
        detectCalls: Bool = true,
        detectSound: Bool = true,
        callsAtTop: Bool = true,
        detectScreenSharing: Bool = true,
        micIgnoredApps: [AppID] = [],
        apiEnabled: Bool = true,
        apiPort: Int = SidestageSettings.defaultAPIPort,
        apiAllowedOrigins: [String] = [],
        pinnedRanks: [PinnedRank] = [],
        shrinkIdlePins: Bool = false,
        idleRank: Int = SidestageSettings.defaultIdleRank,
        fullSizePins: [ItemKey] = []
    ) {
        self.maxRecent = maxRecent
        self.showOtherSpaces = showOtherSpaces
        self.multiWindowClick = multiWindowClick
        self.iconSize = iconSize
        self.background = background
        self.itemSpacing = itemSpacing
        self.sectionSpacing = sectionSpacing
        self.showSectionDivider = showSectionDivider
        self.otherSpaceOpacity = otherSpaceOpacity
        self.showSpaceNumbers = showSpaceNumbers
        self.showLooseWindows = showLooseWindows
        self.looseWindowsPosition = looseWindowsPosition
        self.showFullScreenWindows = showFullScreenWindows
        self.stripAboveWindows = stripAboveWindows
        self.launchAtLogin = launchAtLogin
        self.detectCalls = detectCalls
        self.detectSound = detectSound
        self.callsAtTop = callsAtTop
        self.detectScreenSharing = detectScreenSharing
        self.micIgnoredApps = micIgnoredApps
        self.apiEnabled = apiEnabled
        self.apiPort = apiPort
        self.apiAllowedOrigins = apiAllowedOrigins
        self.pinnedRanks = pinnedRanks
        self.shrinkIdlePins = shrinkIdlePins
        self.idleRank = idleRank
        self.fullSizePins = fullSizePins
    }

    public static let `default` = SidestageSettings()

    /// `maxRecent` clamped to `>= 0`.
    public var effectiveMaxRecent: Int { max(0, maxRecent) }

    /// `itemSpacing` clamped to `itemSpacingRange`; a non-finite value takes the default.
    public var effectiveItemSpacing: Double {
        guard itemSpacing.isFinite else { return SidestageSettings.defaultItemSpacing }
        let range = SidestageSettings.itemSpacingRange
        return min(max(itemSpacing, range.lowerBound), range.upperBound)
    }

    /// `sectionSpacing` clamped to `sectionSpacingRange`; a non-finite value takes the default.
    public var effectiveSectionSpacing: Double {
        guard sectionSpacing.isFinite else { return SidestageSettings.defaultSectionSpacing }
        let range = SidestageSettings.sectionSpacingRange
        return min(max(sectionSpacing, range.lowerBound), range.upperBound)
    }

    /// `otherSpaceOpacity` clamped to `otherSpaceOpacityRange`; a non-finite value takes the default.
    public var effectiveOtherSpaceOpacity: Double {
        guard otherSpaceOpacity.isFinite else { return SidestageSettings.defaultOtherSpaceOpacity }
        let range = SidestageSettings.otherSpaceOpacityRange
        return min(max(otherSpaceOpacity, range.lowerBound), range.upperBound)
    }

    /// `idleRank` clamped to `idleRankRange`.
    public var effectiveIdleRank: Int {
        min(max(idleRank, SidestageSettings.idleRankRange.lowerBound), SidestageSettings.idleRankRange.upperBound)
    }

    /// `apiPort` when it lies in `apiPortRange`, else the default port.
    public var effectiveAPIPort: Int {
        SidestageSettings.apiPortRange.contains(apiPort) ? apiPort : SidestageSettings.defaultAPIPort
    }

    private enum CodingKeys: String, CodingKey {
        case maxRecent, showOtherSpaces, multiWindowClick, iconSize, background,
            itemSpacing, sectionSpacing, showSectionDivider, otherSpaceOpacity, showSpaceNumbers,
            showLooseWindows, looseWindowsPosition, showFullScreenWindows, stripAboveWindows, launchAtLogin,
            detectCalls, detectSound, callsAtTop, detectScreenSharing, micIgnoredApps, apiEnabled, apiPort, apiAllowedOrigins, pinnedRanks,
            shrinkIdlePins, idleRank, fullSizePins
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SidestageSettings.default
        maxRecent = (try? c.decodeIfPresent(Int.self, forKey: .maxRecent)) ?? d.maxRecent
        showOtherSpaces =
            (try? c.decodeIfPresent(Bool.self, forKey: .showOtherSpaces)) ?? d.showOtherSpaces
        multiWindowClick =
            (try? c.decodeIfPresent(MultiWindowClick.self, forKey: .multiWindowClick))
            ?? d.multiWindowClick
        iconSize = (try? c.decodeIfPresent(Double.self, forKey: .iconSize)) ?? d.iconSize
        background =
            (try? c.decodeIfPresent(StripBackground.self, forKey: .background)) ?? d.background
        itemSpacing = (try? c.decodeIfPresent(Double.self, forKey: .itemSpacing)) ?? d.itemSpacing
        sectionSpacing =
            (try? c.decodeIfPresent(Double.self, forKey: .sectionSpacing)) ?? d.sectionSpacing
        showSectionDivider =
            (try? c.decodeIfPresent(Bool.self, forKey: .showSectionDivider))
            ?? d.showSectionDivider
        otherSpaceOpacity =
            (try? c.decodeIfPresent(Double.self, forKey: .otherSpaceOpacity))
            ?? d.otherSpaceOpacity
        showSpaceNumbers =
            (try? c.decodeIfPresent(Bool.self, forKey: .showSpaceNumbers)) ?? d.showSpaceNumbers
        showLooseWindows =
            (try? c.decodeIfPresent(Bool.self, forKey: .showLooseWindows)) ?? d.showLooseWindows
        looseWindowsPosition =
            (try? c.decodeIfPresent(LooseWindowsPosition.self, forKey: .looseWindowsPosition))
            ?? d.looseWindowsPosition
        showFullScreenWindows =
            (try? c.decodeIfPresent(Bool.self, forKey: .showFullScreenWindows))
            ?? d.showFullScreenWindows
        stripAboveWindows =
            (try? c.decodeIfPresent(Bool.self, forKey: .stripAboveWindows)) ?? d.stripAboveWindows
        launchAtLogin =
            (try? c.decodeIfPresent(Bool.self, forKey: .launchAtLogin)) ?? d.launchAtLogin
        detectCalls = (try? c.decodeIfPresent(Bool.self, forKey: .detectCalls)) ?? d.detectCalls
        detectSound = (try? c.decodeIfPresent(Bool.self, forKey: .detectSound)) ?? d.detectSound
        callsAtTop = (try? c.decodeIfPresent(Bool.self, forKey: .callsAtTop)) ?? d.callsAtTop
        detectScreenSharing =
            (try? c.decodeIfPresent(Bool.self, forKey: .detectScreenSharing)) ?? d.detectScreenSharing
        micIgnoredApps = (try? c.decodeIfPresent([AppID].self, forKey: .micIgnoredApps)) ?? d.micIgnoredApps
        apiEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .apiEnabled)) ?? d.apiEnabled
        apiPort = (try? c.decodeIfPresent(Int.self, forKey: .apiPort)) ?? d.apiPort
        apiAllowedOrigins =
            (try? c.decodeIfPresent([String].self, forKey: .apiAllowedOrigins))
            ?? d.apiAllowedOrigins
        let lossy = (try? c.decodeIfPresent([LossyPinnedRank].self, forKey: .pinnedRanks)) ?? []
        pinnedRanks = RankStore(ranks: lossy.compactMap(\.value)).ranks
        shrinkIdlePins =
            (try? c.decodeIfPresent(Bool.self, forKey: .shrinkIdlePins)) ?? d.shrinkIdlePins
        idleRank = (try? c.decodeIfPresent(Int.self, forKey: .idleRank)) ?? d.idleRank
        fullSizePins = (try? c.decodeIfPresent([ItemKey].self, forKey: .fullSizePins)) ?? d.fullSizePins
    }

    private struct LossyPinnedRank: Decodable {
        let value: PinnedRank?
        init(from decoder: any Decoder) throws {
            value = try? PinnedRank(from: decoder)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(maxRecent, forKey: .maxRecent)
        try c.encode(showOtherSpaces, forKey: .showOtherSpaces)
        try c.encode(multiWindowClick, forKey: .multiWindowClick)
        try c.encode(iconSize, forKey: .iconSize)
        try c.encode(background, forKey: .background)
        try c.encode(itemSpacing, forKey: .itemSpacing)
        try c.encode(sectionSpacing, forKey: .sectionSpacing)
        try c.encode(showSectionDivider, forKey: .showSectionDivider)
        try c.encode(otherSpaceOpacity, forKey: .otherSpaceOpacity)
        try c.encode(showSpaceNumbers, forKey: .showSpaceNumbers)
        try c.encode(showLooseWindows, forKey: .showLooseWindows)
        try c.encode(looseWindowsPosition, forKey: .looseWindowsPosition)
        try c.encode(showFullScreenWindows, forKey: .showFullScreenWindows)
        try c.encode(stripAboveWindows, forKey: .stripAboveWindows)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encode(detectCalls, forKey: .detectCalls)
        try c.encode(detectSound, forKey: .detectSound)
        try c.encode(callsAtTop, forKey: .callsAtTop)
        try c.encode(detectScreenSharing, forKey: .detectScreenSharing)
        try c.encode(micIgnoredApps, forKey: .micIgnoredApps)
        try c.encode(apiEnabled, forKey: .apiEnabled)
        try c.encode(apiPort, forKey: .apiPort)
        try c.encode(apiAllowedOrigins, forKey: .apiAllowedOrigins)
        try c.encode(pinnedRanks, forKey: .pinnedRanks)
        try c.encode(shrinkIdlePins, forKey: .shrinkIdlePins)
        try c.encode(idleRank, forKey: .idleRank)
        try c.encode(fullSizePins, forKey: .fullSizePins)
    }
}
