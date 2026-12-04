// What the helper knows about the user's voice state, and the Sidestage status it wants.

import Foundation

public struct VoiceState: Equatable, Sendable {
    /// The selected voice channel (GET_SELECTED_VOICE_CHANNEL, then VOICE_CHANNEL_SELECT).
    public var channelID: String?
    /// The last VOICE_CONNECTION_STATUS was DISCONNECTED. A new channel or VOICE_CONNECTED
    /// (Discord repeats it every 5 s while connected) clears it.
    public var disconnected = false
    public var mute = false
    public var deaf = false

    public init(channelID: String? = nil, disconnected: Bool = false, mute: Bool = false, deaf: Bool = false) {
        self.channelID = channelID
        self.disconnected = disconnected
        self.mute = mute
        self.deaf = deaf
    }

    public var inChannel: Bool { channelID != nil && !disconnected }

    public mutating func apply(_ event: VoiceEvent) {
        switch event {
        case .settings(let mute, let deaf):
            if let mute { self.mute = mute }
            if let deaf { self.deaf = deaf }
        case .channel(let id):
            channelID = id
            disconnected = false
        case .connection(let state):
            if state == "DISCONNECTED" {
                disconnected = true
            } else if state == "VOICE_CONNECTED" {
                disconnected = false
            }
        }
    }

    /// The status to show in Sidestage: a call while in a channel, nothing otherwise.
    public var desiredStatus: DesiredStatus? {
        guard inChannel else { return nil }
        var flags: [String] = []
        if mute || deaf { flags.append("mic-off") }
        if deaf { flags.append("deafened") }
        return DesiredStatus(flags: flags)
    }

    /// One line for logs.
    public var summary: String {
        "in-channel=\(inChannel) mute=\(mute) deaf=\(deaf)"
    }
}

/// The body of `PUT /v1/apps/com.hnc.Discord/status`.
public struct DesiredStatus: Equatable, Sendable, Encodable {
    public var state = "call"
    public var prominence = "top"
    public var ttl = 30
    public var flags: [String]

    public init(flags: [String]) {
        self.flags = flags
    }

    public func jsonBody() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }
}

/// What to send to Sidestage next.
public enum ReportAction: Equatable, Sendable {
    case put(DesiredStatus)
    case delete
}

/// Decides when to send: at once on every change, again every `refreshInterval` while a
/// status is wanted (it expires after its ttl otherwise), and a DELETE until one went through
/// when no status is wanted. A failed send is retried on the next refresh tick.
public struct ReportPlanner: Equatable, Sendable {
    public static let refreshInterval: TimeInterval = 15

    public private(set) var desired: DesiredStatus?
    /// What Sidestage was last told successfully; nil = nothing (or a DELETE went through).
    public private(set) var confirmed: DesiredStatus?
    /// The last send of the current `desired`, successful or not.
    public private(set) var lastAttempt: Date?
    /// A status may be shown: a DELETE is needed before "nothing" is true.
    private var mayBeShown = false

    public init() {}

    /// Sets what should be shown. A change makes the next action due at once.
    public mutating func setDesired(_ status: DesiredStatus?) {
        guard status != desired else { return }
        desired = status
        lastAttempt = nil
    }

    /// The send that is due at `now`, if any.
    public func nextAction(now: Date) -> ReportAction? {
        let due = lastAttempt.map { now.timeIntervalSince($0) >= Self.refreshInterval } ?? true
        if let desired {
            return due ? .put(desired) : nil
        }
        return mayBeShown && due ? .delete : nil
    }

    /// Records the result of `action` sent at `now`.
    public mutating func record(_ action: ReportAction, succeeded: Bool, now: Date) {
        lastAttempt = now
        switch action {
        case .put(let status):
            mayBeShown = true
            if succeeded { confirmed = status }
        case .delete:
            if succeeded {
                confirmed = nil
                mayBeShown = false
            }
        }
    }
}
