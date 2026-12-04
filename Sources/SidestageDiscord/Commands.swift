// `sidestage-discord setup …` and `sidestage-discord status`.

import Foundation
import SidestageDiscordKit

enum Commands {
    static let usage = """
        usage:
          sidestage-discord                                   run the helper (Sidestage starts it)
          sidestage-discord setup <client id> <client secret> save your Discord application
          sidestage-discord status                            show what the helper sees
        """

    static func setup(_ arguments: [String], paths: HelperPaths) -> Int32 {
        guard arguments.count == 2 else {
            printError("error: setup needs the client id and the client secret\n\n\(usage)")
            return 2
        }
        let id = arguments[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = arguments[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard DiscordConfig.isPlausibleClientID(id) else {
            printError("error: the client id is the application id from the Discord developer portal (digits only)")
            return 2
        }
        guard !secret.isEmpty else {
            printError("error: the client secret is empty")
            return 2
        }
        do {
            try SecureFile.write(DiscordConfig(clientID: id, clientSecret: secret).encoded(), to: paths.config)
        } catch {
            printError("error: cannot write \(paths.config.path): \(error)")
            return 1
        }
        let tokens = TokenStore(paths: paths)
        let own = (try? Data(contentsOf: paths.tokenCache)).flatMap(DiscordToken.decode)
        let hasToken = TokenSelection.choose(own: own, spike: tokens.spikeToken(), clientID: id).token != nil
        print("Saved \(paths.config.path) (readable by you only).")
        print("")
        print("What happens next:")
        print("- Sidestage runs this helper by itself. It reads the file within 30 seconds; no restart needed.")
        if hasToken {
            print("- A token for this application is already there, so Discord should not ask again.")
        } else {
            print("- Discord then asks once whether your application may connect. Approve it in Discord.")
        }
        print("- While you are in a voice channel, Sidestage shows Discord in its live section with your")
        print("  mute state on the icon.")
        print("")
        print("Check with: \(CommandLine.arguments.first ?? "sidestage-discord") status")
        print("Log: \(paths.log.path)")
        return 0
    }

    static func status(paths: HelperPaths) -> Int32 {
        let config = (try? Data(contentsOf: paths.config)).flatMap(DiscordConfig.decode)
        if let config {
            print("config:   \(paths.config.path) (client id \(config.clientID))")
        } else if FileManager.default.fileExists(atPath: paths.config.path) {
            print("config:   \(paths.config.path) is not valid (needs client_id and client_secret)")
        } else {
            print("config:   none; run `sidestage-discord setup <client id> <client secret>`")
        }

        let tokens = TokenStore(paths: paths)
        let own = (try? Data(contentsOf: paths.tokenCache)).flatMap(DiscordToken.decode)
        if let own {
            let state = own.isExpired(now: Date(), margin: 0) ? "expired" : "valid"
            let other = config.map { $0.clientID == own.clientID ? "" : ", for another client id" } ?? ""
            print("token:    \(state) until \(TokenStore.format(own.expiresAt))\(other)")
        } else if let spike = tokens.spikeToken(), spike.clientID == config?.clientID {
            print("token:    none yet; the spike's token (until \(TokenStore.format(spike.expiresAt))) will be imported")
        } else if let spike = tokens.spikeToken() {
            print("token:    none (spike S11 left one for client id \(spike.clientID); it is used when setup has that id)")
        } else {
            print("token:    none")
        }

        let socketPath = DiscordSocketLocator.find(
            in: DiscordSocketLocator.temporaryFolders(), exists: { FileManager.default.fileExists(atPath: $0) })
        print("discord:  \(socketPath ?? "no discord-ipc socket (Discord not running?)")")

        let endpoint = SidestageEndpoint.fromSettings(try? Data(contentsOf: paths.sidestageSettings))
        print("sidestage: API \(endpoint.enabled ? "on" : "off"), port \(endpoint.port)")

        guard let config, let socketPath else { return 1 }
        var messages: [String] = []
        do {
            let session = try DiscordSession(
                socketPath: socketPath, config: config, tokens: tokens, log: { messages.append($0) })
            defer { session.close() }
            try session.handshake()
            let user = try session.authenticate(mayPrompt: nil)
            var voice = VoiceState()
            for event in try session.readVoiceState() { voice.apply(event) }
            for message in messages { print("          \(message)") }
            print("login:    ok (\(user))")
            print("voice:    in-channel=\(voice.inChannel) mute=\(voice.mute) deaf=\(voice.deaf)")
            if let status = voice.desiredStatus {
                print("reports:  call flags=[\(status.flags.joined(separator: ","))]")
            } else {
                print("reports:  nothing (not in a voice channel)")
            }
            return 0
        } catch SessionError.needsApproval {
            for message in messages { print("          \(message)") }
            print("login:    needs approval in Discord (AUTHORIZE). The running helper asks for it;")
            print("          this command does not.")
            return 1
        } catch {
            for message in messages { print("          \(message)") }
            print("login:    failed: \(error)")
            return 1
        }
    }

    static func printError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
