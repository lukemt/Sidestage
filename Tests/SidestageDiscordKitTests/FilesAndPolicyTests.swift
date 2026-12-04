import Foundation
import Testing

@testable import SidestageDiscordKit

private func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sidestage-discord-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Helper files")
struct HelperFileTests {
    @Test func paths() {
        let paths = HelperPaths(home: URL(fileURLWithPath: "/Users/x"))
        #expect(paths.config.path == "/Users/x/Library/Application Support/Sidestage/discord.json")
        #expect(paths.tokenCache.path == "/Users/x/Library/Application Support/Sidestage/discord-token.json")
        #expect(paths.spikeTokenCache.path == "/Users/x/.cache/sidestage-discord-token.json")
        #expect(paths.sidestageAPIToken.path == "/Users/x/Library/Application Support/Sidestage/api-token")
        #expect(paths.log.path == "/Users/x/Library/Logs/Sidestage/discord-helper.log")
    }

    @Test func configRoundTripAndValidation() {
        let config = DiscordConfig(clientID: "123456789012345678", clientSecret: "s3cr3t")
        #expect(DiscordConfig.decode(config.encoded()) == config)
        let text = String(decoding: config.encoded(), as: UTF8.self)
        #expect(text.contains("\"client_id\""))
        #expect(text.contains("\"client_secret\""))
        #expect(DiscordConfig.decode(Data(#"{"client_id":" 1 ","client_secret":" x "}"#.utf8))
            == DiscordConfig(clientID: "1", clientSecret: "x"))
        #expect(DiscordConfig.decode(Data(#"{"client_id":"1","client_secret":""}"#.utf8)) == nil)
        #expect(DiscordConfig.decode(Data(#"{"client_id":"1"}"#.utf8)) == nil)
        #expect(DiscordConfig.decode(Data("garbage".utf8)) == nil)

        #expect(DiscordConfig.isPlausibleClientID("123456789012345678"))
        #expect(!DiscordConfig.isPlausibleClientID("12"))
        #expect(!DiscordConfig.isPlausibleClientID("12345678901234567a"))
    }

    @Test func tokenFromResponseAndCache() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let response = Data(#"{"token_type":"Bearer","access_token":"A","expires_in":604800,"refresh_token":"R","scope":"rpc identify"}"#.utf8)
        let token = try #require(DiscordToken.fromTokenResponse(response, clientID: "1", receivedAt: now))
        #expect(token == DiscordToken(accessToken: "A", refreshToken: "R", expiresAt: now.addingTimeInterval(604_800), clientID: "1"))
        #expect(DiscordToken.decode(token.encoded()) == token)
        #expect(!token.isExpired(now: now))
        #expect(token.isExpired(now: now.addingTimeInterval(604_800 - 60)))

        // A refresh answer without a refresh token keeps the old one.
        let refresh = Data(#"{"access_token":"B","expires_in":10}"#.utf8)
        let renewed = try #require(DiscordToken.fromTokenResponse(refresh, clientID: "1", receivedAt: now, previousRefreshToken: "R"))
        #expect(renewed.refreshToken == "R")
        #expect(DiscordToken.fromTokenResponse(Data(#"{"error":"invalid_grant"}"#.utf8), clientID: "1", receivedAt: now) == nil)
    }

    @Test func spikeTokenImport() throws {
        let written = Date(timeIntervalSince1970: 1_800_000_000)
        let spikeData = Data(#"{"token_type":"Bearer","access_token":"A","expires_in":604800,"refresh_token":"R","scope":"rpc identify","client_id":"9"}"#.utf8)
        let spike = try #require(DiscordToken.fromSpikeCache(spikeData, writtenAt: written))
        #expect(spike.clientID == "9")
        #expect(spike.expiresAt == written.addingTimeInterval(604_800))
        #expect(DiscordToken.fromSpikeCache(Data(#"{"access_token":"A"}"#.utf8), writtenAt: written) == nil)

        let own = DiscordToken(accessToken: "O", refreshToken: nil, expiresAt: written, clientID: "9")
        let other = DiscordToken(accessToken: "X", refreshToken: nil, expiresAt: written, clientID: "8")
        #expect(TokenSelection.choose(own: own, spike: spike, clientID: "9") == (own, false))
        #expect(TokenSelection.choose(own: nil, spike: spike, clientID: "9") == (spike, true))
        #expect(TokenSelection.choose(own: other, spike: spike, clientID: "9") == (spike, true))
        #expect(TokenSelection.choose(own: nil, spike: spike, clientID: "7") == (nil, false))
        #expect(TokenSelection.choose(own: nil, spike: nil, clientID: "9") == (nil, false))
    }

    @Test func sidestageEndpointFromSettings() {
        #expect(SidestageEndpoint.fromSettings(nil) == SidestageEndpoint(enabled: true, port: 47600))
        #expect(SidestageEndpoint.fromSettings(Data(#"{"maxRecent":3}"#.utf8)) == SidestageEndpoint(enabled: true, port: 47600))
        #expect(SidestageEndpoint.fromSettings(Data(#"{"apiPort":48000,"apiEnabled":false}"#.utf8))
            == SidestageEndpoint(enabled: false, port: 48000))
        #expect(SidestageEndpoint.fromSettings(Data(#"{"apiPort":80}"#.utf8)).port == 47600)
        #expect(SidestageEndpoint.fromSettings(Data("{".utf8)).port == 47600)
    }

    @Test func secureFilesAreForTheUserOnly() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sub/discord.json")
        try SecureFile.write(Data("one".utf8), to: file)
        try SecureFile.write(Data("two".utf8), to: file)
        #expect(try String(contentsOf: file, encoding: .utf8) == "two")
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        // No temporary files are left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["discord.json"])
    }

    @Test func logRotates() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = HelperLog(fileURL: folder.appendingPathComponent("logs/discord-helper.log"), maxBytes: 200)
        for index in 0..<10 { log.write("line \(index) with some padding text") }
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(text.contains("line 9"))
        #expect(text.split(separator: "\n").allSatisfy { $0.range(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} "#, options: .regularExpression) != nil })
        #expect(FileManager.default.fileExists(atPath: log.fileURL.path + ".1"))
        #expect(text.utf8.count <= 200)
    }
}

@Suite("Helper policies")
struct HelperPolicyTests {
    @Test func promptAtMostEveryTenMinutes() {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        var throttle = PromptThrottle()
        #expect(throttle.mayPrompt(now: now))
        throttle.recordPrompt(now: now)
        #expect(!throttle.mayPrompt(now: now.addingTimeInterval(599)))
        #expect(throttle.mayPrompt(now: now.addingTimeInterval(600)))
        #expect(throttle.nextAllowed(now: now.addingTimeInterval(10)) == now.addingTimeInterval(600))
    }

    @Test func reconnectBackoff() {
        var backoff = ReconnectBackoff()
        #expect((0..<6).map { _ in backoff.nextDelay() } == [5, 10, 20, 40, 60, 60])
        backoff.reset()
        #expect(backoff.nextDelay() == 5)
    }

    @Test func socketCandidates() {
        let paths = DiscordSocketLocator.candidates(in: ["/a/", "/a", "", "/tmp"])
        #expect(paths.count == 20)
        #expect(paths.first == "/a/discord-ipc-0")
        #expect(paths[9] == "/a/discord-ipc-9")
        #expect(paths[10] == "/tmp/discord-ipc-0")
        #expect(DiscordSocketLocator.find(in: ["/a"], exists: { $0.hasSuffix("-3") || $0.hasSuffix("-5") }) == "/a/discord-ipc-3")
        #expect(DiscordSocketLocator.find(in: ["/a"], exists: { _ in false }) == nil)
        #expect(DiscordSocketLocator.temporaryFolders(environment: ["TMPDIR": "/x/"]).first == "/x/")
        #expect(DiscordSocketLocator.temporaryFolders(environment: [:]).last == "/tmp")
    }

    @Test func oauthForms() {
        let config = DiscordConfig(clientID: "1", clientSecret: "a b&c=d/é")
        let body = String(decoding: DiscordOAuth.encodeForm(DiscordOAuth.authorizationCodeForm(config: config, code: "C")), as: UTF8.self)
        #expect(body == "client_id=1&client_secret=a%20b%26c%3Dd%2F%C3%A9&grant_type=authorization_code&code=C&redirect_uri=http%3A%2F%2Flocalhost")
        let refresh = String(decoding: DiscordOAuth.encodeForm(DiscordOAuth.refreshForm(config: config, refreshToken: "R-1")), as: UTF8.self)
        #expect(refresh.contains("grant_type=refresh_token&refresh_token=R-1"))
        let request = DiscordOAuth.request([("a", "b")])
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://discord.com/api/oauth2/token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
    }
}
