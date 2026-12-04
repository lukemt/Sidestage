// One connection to the Discord app: handshake, login, reading the voice state, subscribing.

import Foundation
import SidestageDiscordKit

enum SessionError: Error, CustomStringConvertible {
    /// SIGTERM, SIGINT or the parent process went away.
    case stop
    /// The login needs AUTHORIZE (a prompt in Discord), which the caller did not allow.
    case needsApproval
    /// The login needs AUTHORIZE, but the last prompt was less than 10 minutes ago.
    case approvalThrottled
    case notApproved(String)
    case oauth(OAuthClient.Failure)
    case commandFailed(String, String)
    case configChanged

    var description: String {
        switch self {
        case .stop: "stopping"
        case .needsApproval: "a new approval in Discord is needed"
        case .approvalThrottled: "waiting before asking Discord for approval again"
        case .notApproved(let reason): "not approved in Discord: \(reason)"
        case .oauth(let failure): "token request failed: \(failure)"
        case .commandFailed(let command, let reason): "\(command) failed: \(reason)"
        case .configChanged: "discord.json changed"
        }
    }
}

final class DiscordSession {
    let config: DiscordConfig
    let client: DiscordRPCClient
    let tokens: TokenStore
    let log: (String) -> Void

    init(socketPath: String, config: DiscordConfig, tokens: TokenStore, log: @escaping (String) -> Void) throws {
        self.config = config
        self.tokens = tokens
        self.log = log
        client = DiscordRPCClient(socket: try DiscordIPCSocket(path: socketPath))
    }

    func close() {
        client.socket.close()
    }

    func handshake() throws {
        try client.handshake(clientID: config.clientID)
    }

    /// Logs in with the cached token, refreshing it when it expired or was refused. Without a
    /// usable token it asks Discord (AUTHORIZE, a prompt for the user) if `mayPrompt` allows;
    /// `mayPrompt` nil never asks (and keeps a refused token). Returns the user name.
    @discardableResult
    func authenticate(mayPrompt: (() -> Bool)?) throws -> String {
        var token = tokens.load(clientID: config.clientID, log: log)
        var refreshed = false
        if let current = token, current.isExpired(now: Date()) {
            log("AUTH token expired, refreshing")
            token = try refresh(current)
            refreshed = true
        }
        if let current = token {
            let answer = try login(current)
            if !answer.isError { return userName(answer) }
            log("AUTH token refused: \(answer.errorDescription)")
            if !refreshed, let renewed = try refresh(current) {
                let again = try login(renewed)
                if !again.isError { return userName(again) }
                log("AUTH refreshed token refused too: \(again.errorDescription)")
            }
            // Only the daemon throws a refused token away; `status` leaves the files alone.
            if mayPrompt != nil { tokens.discard() }
        }

        guard let mayPrompt else { throw SessionError.needsApproval }
        guard mayPrompt() else { throw SessionError.approvalThrottled }
        log("AUTH asking for approval: Discord shows a prompt now")
        let answer = try client.call("AUTHORIZE", timeout: 300) {
            DiscordRPC.authorize(clientID: config.clientID, nonce: $0)
        }
        guard let code = answer.authorizationCode else {
            throw SessionError.notApproved(answer.errorDescription)
        }
        let fields = DiscordOAuth.authorizationCodeForm(config: config, code: code)
        switch OAuthClient.requestToken(fields, clientID: config.clientID) {
        case .failure(let failure):
            throw SessionError.oauth(failure)
        case .success(let fresh):
            save(fresh)
            log("AUTH approved, token expires \(TokenStore.format(fresh.expiresAt))")
            let answer = try login(fresh)
            guard !answer.isError else {
                throw SessionError.commandFailed("AUTHENTICATE", answer.errorDescription)
            }
            return userName(answer)
        }
    }

    /// The current voice settings and channel, as events.
    func readVoiceState() throws -> [VoiceEvent] {
        let settings = try client.call("GET_VOICE_SETTINGS") { DiscordRPC.command("GET_VOICE_SETTINGS", nonce: $0) }
        guard let settingsEvent = VoiceEvent.fromVoiceSettings(settings) else {
            throw SessionError.commandFailed("GET_VOICE_SETTINGS", settings.errorDescription)
        }
        let channel = try client.call("GET_SELECTED_VOICE_CHANNEL") {
            DiscordRPC.command("GET_SELECTED_VOICE_CHANNEL", nonce: $0)
        }
        guard let channelEvent = VoiceEvent.fromSelectedChannel(channel) else {
            throw SessionError.commandFailed("GET_SELECTED_VOICE_CHANNEL", channel.errorDescription)
        }
        return [settingsEvent, channelEvent]
    }

    func subscribe() throws {
        for event in DiscordRPC.voiceEvents {
            let answer = try client.call("SUBSCRIBE \(event)") { DiscordRPC.subscribe(event, nonce: $0) }
            if answer.isError { throw SessionError.commandFailed("SUBSCRIBE \(event)", answer.errorDescription) }
        }
    }

    private func login(_ token: DiscordToken) throws -> RPCMessage {
        try client.call("AUTHENTICATE") { DiscordRPC.authenticate(accessToken: token.accessToken, nonce: $0) }
    }

    /// A new token from the refresh token; nil when Discord refused (the token is useless),
    /// throws when Discord could not be reached.
    private func refresh(_ token: DiscordToken) throws -> DiscordToken? {
        guard let refreshToken = token.refreshToken else { return nil }
        let fields = DiscordOAuth.refreshForm(config: config, refreshToken: refreshToken)
        switch OAuthClient.requestToken(fields, clientID: config.clientID, previousRefreshToken: refreshToken) {
        case .success(let fresh):
            save(fresh)
            log("AUTH token refreshed, expires \(TokenStore.format(fresh.expiresAt))")
            return fresh
        case .failure(.network(let text)):
            throw SessionError.oauth(.network(text))
        case .failure(let failure):
            log("AUTH refresh refused: \(failure)")
            return nil
        }
    }

    private func save(_ token: DiscordToken) {
        do {
            try tokens.save(token)
        } catch {
            log("AUTH cannot write \(tokens.paths.tokenCache.path): \(error)")
        }
    }

    private func userName(_ answer: RPCMessage) -> String {
        ((answer.data?["user"] as? [String: Any])?["username"] as? String) ?? "?"
    }
}
