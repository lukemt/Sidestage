// The helper's files: its configuration, the token cache, Sidestage's port and API token.

import Foundation

public struct HelperPaths: Sendable {
    /// `~/Library/Application Support/Sidestage`.
    public var supportFolder: URL
    public var home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        supportFolder = home.appendingPathComponent("Library/Application Support/Sidestage", isDirectory: true)
    }

    public var config: URL { supportFolder.appendingPathComponent("discord.json") }
    public var tokenCache: URL { supportFolder.appendingPathComponent("discord-token.json") }
    /// Where spike S11 (`spikes/s11-discord/probe.py`) kept its token.
    public var spikeTokenCache: URL { home.appendingPathComponent(".cache/sidestage-discord-token.json") }
    public var sidestageSettings: URL { supportFolder.appendingPathComponent("settings.json") }
    public var sidestageAPIToken: URL { supportFolder.appendingPathComponent("api-token") }
    public var log: URL { home.appendingPathComponent("Library/Logs/Sidestage/discord-helper.log") }
}

/// `discord.json`: the user's own Discord application.
public struct DiscordConfig: Codable, Equatable, Sendable {
    public var clientID: String
    public var clientSecret: String

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
    }

    public init(clientID: String, clientSecret: String) {
        self.clientID = clientID
        self.clientSecret = clientSecret
    }

    /// nil when the data is no config or a field is empty.
    public static func decode(_ data: Data) -> DiscordConfig? {
        guard let config = try? JSONDecoder().decode(DiscordConfig.self, from: data) else { return nil }
        let id = config.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = config.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !secret.isEmpty else { return nil }
        return DiscordConfig(clientID: id, clientSecret: secret)
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return ((try? encoder.encode(self)) ?? Data()) + Data("\n".utf8)
    }

    /// Discord application ids are snowflakes: digits only.
    public static func isPlausibleClientID(_ text: String) -> Bool {
        (15...25).contains(text.count) && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// `discord-token.json`: the OAuth tokens for one client id.
public struct DiscordToken: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var clientID: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresAt = "expires_at"
        case clientID = "client_id"
    }

    public init(accessToken: String, refreshToken: String?, expiresAt: Date, clientID: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.clientID = clientID
    }

    /// Expired, or expiring within `margin` seconds.
    public func isExpired(now: Date, margin: TimeInterval = 300) -> Bool {
        expiresAt.timeIntervalSince(now) < margin
    }

    /// From the answer of Discord's token endpoint (`access_token`, `refresh_token`,
    /// `expires_in`). A refresh answer without a new refresh token keeps `previousRefreshToken`.
    public static func fromTokenResponse(
        _ data: Data, clientID: String, receivedAt: Date, previousRefreshToken: String? = nil
    ) -> DiscordToken? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty
        else { return nil }
        let expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue ?? 604_800
        return DiscordToken(
            accessToken: access,
            refreshToken: (object["refresh_token"] as? String) ?? previousRefreshToken,
            expiresAt: receivedAt.addingTimeInterval(expiresIn),
            clientID: clientID)
    }

    /// The spike's cache is the raw token answer plus `client_id`; it has no date, so the time
    /// the file was written stands in for the time the token was issued.
    public static func fromSpikeCache(_ data: Data, writtenAt: Date) -> DiscordToken? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let clientID = object["client_id"] as? String
        else { return nil }
        return fromTokenResponse(data, clientID: clientID, receivedAt: writtenAt)
    }

    public static func decode(_ data: Data) -> DiscordToken? {
        try? Self.decoder.decode(DiscordToken.self, from: data)
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return ((try? encoder.encode(self)) ?? Data()) + Data("\n".utf8)
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Where and how to reach Sidestage's local API (rule 26), read anew before every send.
public struct SidestageEndpoint: Equatable, Sendable {
    public static let defaultPort = 47600
    public static let portRange = 1024...65535

    public var enabled: Bool
    public var port: Int

    public init(enabled: Bool = true, port: Int = SidestageEndpoint.defaultPort) {
        self.enabled = enabled
        self.port = port
    }

    /// From Sidestage's `settings.json` (`apiEnabled`, `apiPort`); missing or odd values give
    /// the defaults, like Sidestage's own `effectiveAPIPort`.
    public static func fromSettings(_ data: Data?) -> SidestageEndpoint {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return SidestageEndpoint()
        }
        let enabled = (object["apiEnabled"] as? Bool) ?? true
        var port = defaultPort
        if let number = object["apiPort"] as? NSNumber, portRange.contains(number.intValue) {
            port = number.intValue
        }
        return SidestageEndpoint(enabled: enabled, port: port)
    }
}

public enum SecureFile {
    /// Writes `data` to `url` readable by the user only (mode 0600): a new file is created with
    /// that mode in the same folder and renamed over the old one.
    public static func write(_ data: Data, to url: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temporary.path, url.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? manager.removeItem(at: temporary)
            throw error
        }
    }
}

public enum TokenSelection {
    /// The token to use for `clientID`: the own cache when it belongs to that client id;
    /// otherwise the spike's token for the same client id, to be imported (the user approved
    /// that application once already, so no second prompt).
    public static func choose(
        own: DiscordToken?, spike: DiscordToken?, clientID: String
    ) -> (token: DiscordToken?, imported: Bool) {
        if let own, own.clientID == clientID { return (own, false) }
        if let spike, spike.clientID == clientID { return (spike, true) }
        return (nil, false)
    }
}
