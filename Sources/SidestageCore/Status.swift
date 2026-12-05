// App status (rule 19) and its prominence in the strip (rules 20-22). The core has no clock:
// every time is passed in as a `Date`.

import Foundation

/// How strongly a status claims a place in the strip.
/// `normal` changes only the look, `keep` exempts the app's item from the `maxRecent` cut and
/// gives an app without windows a status item (rules 21, 22), `top` moves the app's item into
/// the live section (rule 20). Ordered `normal < keep < top`.
public enum StatusProminence: String, Sendable, Hashable, Codable, CaseIterable, Comparable {
    case normal
    case keep
    case top

    private var rank: Int {
        switch self {
        case .normal: 0
        case .keep: 1
        case .top: 2
        }
    }

    public static func < (lhs: StatusProminence, rhs: StatusProminence) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Who set a status (rule 19). `allCases` is in resolution order: `api` wins over `announce`,
/// which wins over `mic`.
public enum StatusSource: String, Sendable, Hashable, Codable, CaseIterable {
    /// Sent by the app or a helper through the local HTTP API.
    case api
    /// Left behind by an announcement until the item is clicked (rule 24).
    case announce
    /// The built-in microphone detector (rule 25).
    case mic
    /// The built-in detector of apps playing sound (rule 25).
    case sound
}

/// How a status image is combined with the app icon.
public enum StatusImageMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// Drawn over the icon.
    case over
    /// Drawn instead of the icon.
    case replace
}

/// Extra emphasis drawn around an item with a status.
public enum StatusEffect: String, Sendable, Hashable, Codable, CaseIterable {
    case glow
    case pulse
}

/// One status of one app from one source (rule 19).
///
/// Invariant (kept by `StatusBook`): `expiresAt`, when set, is the moment the status stops
/// counting; nil means it lasts until cleared.
public struct AppStatus: Sendable, Hashable, Codable {
    /// What the app is doing, e.g. `call`, `working`, `attention`. Free text chosen by the app.
    public var state: String
    /// Refinements of `state`, e.g. `mic-off`.
    public var flags: [String]
    public var prominence: StatusProminence
    /// Image link (http, https or file URL) for the look, when the app sent one.
    public var image: String?
    public var mode: StatusImageMode
    public var effect: StatusEffect?
    /// Colour for the effect or badge, as sent (e.g. `#ff3b30`).
    public var color: String?
    /// Badge count, when the status has one.
    public var count: Int?
    /// URL to open when the item is clicked.
    public var open: String?
    /// When this status began. Orders the live section (rule 20).
    public var startedAt: Date
    /// When this status stops counting; nil = no expiry.
    public var expiresAt: Date?

    public init(
        state: String,
        flags: [String] = [],
        prominence: StatusProminence = .normal,
        image: String? = nil,
        mode: StatusImageMode = .over,
        effect: StatusEffect? = nil,
        color: String? = nil,
        count: Int? = nil,
        open: String? = nil,
        startedAt: Date,
        expiresAt: Date? = nil
    ) {
        self.state = state
        self.flags = flags
        self.prominence = prominence
        self.image = image
        self.mode = mode
        self.effect = effect
        self.color = color
        self.count = count
        self.open = open
        self.startedAt = startedAt
        self.expiresAt = expiresAt
    }

    /// True when the status no longer counts at `now`.
    public func isExpired(at now: Date) -> Bool {
        expiresAt.map { $0 <= now } ?? false
    }
}

/// All statuses, one per app and source (rule 19).
///
/// Invariants:
/// - `entries` holds no empty app id and no app with an empty source map.
/// - After `prune(now:)` no entry has expired at `now`. `resolved()` does not look at the clock;
///   prune first.
public struct StatusBook: Sendable, Hashable {
    public private(set) var entries: [AppID: [StatusSource: AppStatus]] = [:]

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    /// The status of `app` from `source`, if any.
    public func status(of app: AppID, source: StatusSource) -> AppStatus? {
        entries[app]?[source]
    }

    /// Sets the status of `app` from `source`, replacing the previous one. A replacement with the
    /// same `state` is a refresh and keeps the original `startedAt`, so the live section does not
    /// reorder (rule 20). Empty app ids are ignored.
    public mutating func set(_ status: AppStatus, for app: AppID, source: StatusSource) {
        guard !app.isEmpty else { return }
        var status = status
        if let previous = entries[app]?[source], previous.state == status.state {
            status.startedAt = previous.startedAt
        }
        entries[app, default: [:]][source] = status
    }

    /// Removes the status of `app` from `source`. Returns true if there was one.
    @discardableResult
    public mutating func clear(app: AppID, source: StatusSource) -> Bool {
        guard entries[app]?.removeValue(forKey: source) != nil else { return false }
        if entries[app]?.isEmpty == true { entries[app] = nil }
        return true
    }

    /// Removes every status of `app`. Returns true if there was one.
    @discardableResult
    public mutating func clear(app: AppID) -> Bool {
        entries.removeValue(forKey: app) != nil
    }

    /// Drops every status that has expired at `now`. Returns true if something was dropped.
    @discardableResult
    public mutating func prune(now: Date) -> Bool {
        var dropped = false
        for (app, sources) in entries {
            let kept = sources.filter { !$0.value.isExpired(at: now) }
            guard kept.count != sources.count else { continue }
            dropped = true
            entries[app] = kept.isEmpty ? nil : kept
        }
        return dropped
    }

    /// The earliest `expiresAt` of all entries; nil when nothing expires.
    public var nextExpiry: Date? {
        entries.values.flatMap(\.values).compactMap(\.expiresAt).min()
    }

    /// Rule 19: one status per app. The `api` entry if present, else `announce`, else `mic`, else `sound`;
    /// its `prominence` is the highest and its `startedAt` the earliest of all the app's sources.
    public func resolved() -> [AppID: AppStatus] {
        var result: [AppID: AppStatus] = [:]
        for (app, sources) in entries {
            guard var status = StatusSource.allCases.lazy.compactMap({ sources[$0] }).first
            else { continue }
            for other in sources.values {
                status.prominence = max(status.prominence, other.prominence)
                status.startedAt = min(status.startedAt, other.startedAt)
            }
            result[app] = status
        }
        return result
    }
}
