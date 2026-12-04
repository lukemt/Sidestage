// Building and reading the JSON inside Discord RPC frames.

import Foundation

public enum DiscordRPC {
    /// The scopes the helper asks for: `rpc` reads voice settings, `identify` is required with it.
    public static let scopes = ["rpc", "identify"]
    /// Events the helper subscribes to.
    public static let voiceEvents = ["VOICE_SETTINGS_UPDATE", "VOICE_CHANNEL_SELECT", "VOICE_CONNECTION_STATUS"]

    /// The op 0 handshake.
    public static func handshake(clientID: String) -> DiscordFrame {
        DiscordFrame(.handshake, payload: json(["v": 1, "client_id": clientID]))
    }

    /// An op 1 command. `args` is always present (Discord expects an object).
    public static func command(
        _ cmd: String, args: [String: Any] = [:], event: String? = nil, nonce: String
    ) -> DiscordFrame {
        var body: [String: Any] = ["cmd": cmd, "args": args, "nonce": nonce]
        if let event { body["evt"] = event }
        return DiscordFrame(.frame, payload: json(body))
    }

    public static func authorize(clientID: String, nonce: String) -> DiscordFrame {
        command("AUTHORIZE", args: ["client_id": clientID, "scopes": scopes], nonce: nonce)
    }

    public static func authenticate(accessToken: String, nonce: String) -> DiscordFrame {
        command("AUTHENTICATE", args: ["access_token": accessToken], nonce: nonce)
    }

    public static func subscribe(_ event: String, nonce: String) -> DiscordFrame {
        command("SUBSCRIBE", event: event, nonce: nonce)
    }

    static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

/// One message from Discord (op 1 frames, and the body of an op 2 close).
public struct RPCMessage: @unchecked Sendable {
    public var cmd: String?
    public var event: String?
    public var nonce: String?
    /// `data` when it is an object; nil when absent or JSON null.
    public var data: [String: Any]?
    /// `data` was present and JSON null (GET_SELECTED_VOICE_CHANNEL when in no channel).
    public var dataIsNull: Bool
    /// The top-level object, for close frames (`code`, `message`).
    public var raw: [String: Any]

    public init?(payload: Data) {
        guard let object = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else { return nil }
        raw = object
        cmd = object["cmd"] as? String
        event = object["evt"] as? String
        nonce = object["nonce"] as? String
        data = object["data"] as? [String: Any]
        dataIsNull = object["data"] is NSNull
    }

    /// An answer that reports a failure (`evt` ERROR).
    public var isError: Bool { event == "ERROR" }

    /// The error code and message of an ERROR answer or a close frame.
    public var errorCode: Int? {
        if isError { return (data?["code"] as? NSNumber)?.intValue }
        return (raw["code"] as? NSNumber)?.intValue
    }

    public var errorMessage: String? {
        if isError { return data?["message"] as? String }
        return raw["message"] as? String
    }

    /// A short description for logs, without tokens or codes.
    public var errorDescription: String {
        "\(errorCode.map(String.init) ?? "?") \(errorMessage ?? "unknown error")"
    }

    /// The `code` of an AUTHORIZE answer.
    public var authorizationCode: String? { isError ? nil : data?["code"] as? String }

    /// A voice event the state machine understands; nil for anything else.
    public var voiceEvent: VoiceEvent? {
        guard cmd == "DISPATCH", let event else { return nil }
        return VoiceEvent(event: event, data: data)
    }
}

/// What a voice event or query says.
public enum VoiceEvent: Equatable, Sendable {
    /// Mute and deafen; nil where Discord left a field out.
    case settings(mute: Bool?, deaf: Bool?)
    /// The selected voice channel; nil when the user left it.
    case channel(id: String?)
    /// `VOICE_CONNECTION_STATUS` state, for example `VOICE_CONNECTED` or `DISCONNECTED`.
    case connection(state: String)

    public init?(event: String, data: [String: Any]?) {
        switch event {
        case "VOICE_SETTINGS_UPDATE":
            self = .settings(mute: data?["mute"] as? Bool, deaf: data?["deaf"] as? Bool)
        case "VOICE_CHANNEL_SELECT":
            self = .channel(id: Self.channelID(data?["channel_id"]))
        case "VOICE_CONNECTION_STATUS":
            guard let state = data?["state"] as? String else { return nil }
            self = .connection(state: state)
        default:
            return nil
        }
    }

    /// The answer to GET_VOICE_SETTINGS as an event.
    public static func fromVoiceSettings(_ message: RPCMessage) -> VoiceEvent? {
        guard !message.isError, let data = message.data else { return nil }
        return .settings(mute: data["mute"] as? Bool, deaf: data["deaf"] as? Bool)
    }

    /// The answer to GET_SELECTED_VOICE_CHANNEL as an event (`data` null: no channel).
    public static func fromSelectedChannel(_ message: RPCMessage) -> VoiceEvent? {
        guard !message.isError else { return nil }
        if message.dataIsNull || message.data == nil { return .channel(id: nil) }
        return .channel(id: channelID(message.data?["id"]) ?? "selected")
    }

    static func channelID(_ value: Any?) -> String? {
        switch value {
        case let text as String: return text.isEmpty ? nil : text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}
