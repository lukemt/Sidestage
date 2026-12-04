// Timing rules and small pure helpers of the daemon.

import Foundation

/// AUTHORIZE makes Discord show an approval prompt: at most once per `interval`, so a declined
/// or ignored prompt does not come back at once.
public struct PromptThrottle: Equatable, Sendable {
    public static let interval: TimeInterval = 600

    public private(set) var lastPrompt: Date?

    public init(lastPrompt: Date? = nil) {
        self.lastPrompt = lastPrompt
    }

    public func mayPrompt(now: Date) -> Bool {
        guard let lastPrompt else { return true }
        return now.timeIntervalSince(lastPrompt) >= Self.interval
    }

    /// When the next prompt is allowed.
    public func nextAllowed(now: Date) -> Date {
        guard let lastPrompt else { return now }
        return max(now, lastPrompt.addingTimeInterval(Self.interval))
    }

    public mutating func recordPrompt(now: Date) {
        lastPrompt = now
    }
}

/// Waits between connection attempts: 5 s while Discord is not running; after a connection
/// broke, 5 s doubling up to 60 s, back to 5 s once a session got as far as subscribing.
public struct ReconnectBackoff: Equatable, Sendable {
    public static let initial: TimeInterval = 5
    public static let maximum: TimeInterval = 60

    public private(set) var current: TimeInterval = ReconnectBackoff.initial

    public init() {}

    /// The wait after a failure; the next one is twice as long.
    public mutating func nextDelay() -> TimeInterval {
        let delay = current
        current = min(current * 2, Self.maximum)
        return delay
    }

    public mutating func reset() {
        current = Self.initial
    }
}

public enum DiscordSocketLocator {
    /// `discord-ipc-0` … `discord-ipc-9` in each temporary folder, in that order.
    public static func candidates(in folders: [String]) -> [String] {
        var seen = Set<String>()
        var paths: [String] = []
        for folder in folders where !folder.isEmpty {
            let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
            guard seen.insert(base).inserted else { continue }
            paths += (0..<10).map { "\(base)/discord-ipc-\($0)" }
        }
        return paths
    }

    /// The first candidate that exists.
    public static func find(in folders: [String], exists: (String) -> Bool) -> String? {
        candidates(in: folders).first(where: exists)
    }

    /// `$TMPDIR`, the per-user temporary folder from the system, `/tmp`.
    public static func temporaryFolders(environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var folders: [String] = []
        if let tmp = environment["TMPDIR"] { folders.append(tmp) }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 {
            folders.append(String(cString: buffer))
        }
        folders.append("/tmp")
        return folders
    }
}

/// Discord's OAuth2 token endpoint.
public enum DiscordOAuth {
    public static let tokenURL = URL(string: "https://discord.com/api/oauth2/token")!
    public static let redirectURI = "http://localhost"

    public static func authorizationCodeForm(config: DiscordConfig, code: String) -> [(String, String)] {
        [
            ("client_id", config.clientID), ("client_secret", config.clientSecret),
            ("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirectURI),
        ]
    }

    public static func refreshForm(config: DiscordConfig, refreshToken: String) -> [(String, String)] {
        [
            ("client_id", config.clientID), ("client_secret", config.clientSecret),
            ("grant_type", "refresh_token"), ("refresh_token", refreshToken),
        ]
    }

    /// `application/x-www-form-urlencoded`.
    public static func encodeForm(_ fields: [(String, String)]) -> Data {
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let text = fields.map { name, value in
            let encodedName = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return encodedName + "=" + encodedValue
        }.joined(separator: "&")
        return Data(text.utf8)
    }

    public static func request(_ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: tokenURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = encodeForm(fields)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("sidestage-discord", forHTTPHeaderField: "User-Agent")
        return request
    }
}
