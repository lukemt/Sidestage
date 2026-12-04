import Foundation
import SidestageCore
import SidestageSystem
import Testing

@testable import Sidestage

@MainActor
@Suite("APIRouter")
struct APIRouterTests {
    final class Box { var settings = SidestageSettings() }

    @MainActor private struct Rig {
        let clock = ManualClock()
        let center: StatusCenter
        let box = Box()
        let router: APIRouter

        @MainActor init() {
            center = clock.makeCenter()
            box.settings.apiAllowedOrigins = ["https://ok.example"]
            let box = self.box
            let clock = self.clock
            router = APIRouter(
                center: center, settings: { box.settings }, token: "secret-token",
                now: { clock.now })
        }

        @MainActor func send(
            _ method: String, _ path: String, json: Any? = nil, raw: String? = nil,
            token: String? = "secret-token", origin: String? = nil
        ) async -> HTTPResponse {
            var headers: [String: String] = [:]
            if let token { headers["Authorization"] = "Bearer \(token)" }
            if let origin { headers["Origin"] = origin }
            var body = Data()
            if let json { body = try! JSONSerialization.data(withJSONObject: json) }
            if let raw { body = Data(raw.utf8) }
            return await router.handle(HTTPRequest(method: method, path: path, headers: headers, body: body))
        }
    }

    private func error(_ response: HTTPResponse) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: response.body))?["error"]
    }

    @Test func tokenIsRequired() async {
        let rig = Rig()
        #expect(await rig.send("GET", "/v1/status", token: nil).status == 401)
        #expect(await rig.send("GET", "/v1/status", token: "wrong").status == 401)
        #expect(await rig.send("GET", "/v1/status", token: "secret-token-").status == 401)
        #expect(await rig.send("GET", "/v1/status").status == 200)
        let lower = await rig.router.handle(HTTPRequest(
            method: "GET", path: "/v1/status", headers: ["authorization": "bearer secret-token"]))
        #expect(lower.status == 200)
        #expect(await rig.send("PUT", "/v1/apps/a/status", json: ["state": "x"], token: nil).status == 401)
        #expect(rig.center.resolved.isEmpty)
    }

    @Test func constantTimeCompare() {
        #expect(APIRouter.constantTimeEqual(Array("abc".utf8), Array("abc".utf8)))
        #expect(!APIRouter.constantTimeEqual(Array("abc".utf8), Array("abd".utf8)))
        #expect(!APIRouter.constantTimeEqual(Array("abc".utf8), Array("abcd".utf8)))
        #expect(!APIRouter.constantTimeEqual([], Array("a".utf8)))
        #expect(!APIRouter.isAuthorized("Bearer ", token: ""))
    }

    @Test func foreignOriginsAreRefused() async {
        let rig = Rig()
        let foreign = await rig.send("GET", "/v1/status", origin: "https://evil.example")
        #expect(foreign.status == 403)
        #expect(foreign.headers["Access-Control-Allow-Origin"] == nil)
        #expect(await rig.send("OPTIONS", "/v1/status", token: nil, origin: "https://evil.example").status == 403)
        // Exact match only.
        #expect(await rig.send("GET", "/v1/status", origin: "https://ok.example/").status == 403)
        let allowed = await rig.send("GET", "/v1/status", origin: "https://ok.example")
        #expect(allowed.status == 200)
        #expect(allowed.headers["Access-Control-Allow-Origin"] == "https://ok.example")
        #expect(allowed.headers["Vary"] == "Origin")
        // An allowed page may read why it was refused.
        let unauthorised = await rig.send("GET", "/v1/status", token: nil, origin: "https://ok.example")
        #expect(unauthorised.status == 401)
        #expect(unauthorised.headers["Access-Control-Allow-Origin"] == "https://ok.example")
    }

    @Test func preflightIsAnsweredWithoutToken() async {
        let rig = Rig()
        let response = await rig.send("OPTIONS", "/v1/apps/a/status", token: nil, origin: "https://ok.example")
        #expect(response.status == 204)
        #expect(response.headers["Access-Control-Allow-Origin"] == "https://ok.example")
        #expect(response.headers["Access-Control-Allow-Methods"]?.contains("PUT") == true)
        #expect(response.headers["Access-Control-Allow-Headers"] == "Authorization, Content-Type")
        #expect(response.headers["Access-Control-Allow-Private-Network"] == "true")
        #expect(response.headers["Vary"] == "Origin")
    }

    @Test func unknownRoutesAndWrongMethods() async {
        let rig = Rig()
        #expect(await rig.send("GET", "/v2/status").status == 404)
        #expect(await rig.send("GET", "/v1/apps/a/other").status == 404)
        #expect(await rig.send("GET", "/v1/apps/a").status == 404)
        let post = await rig.send("POST", "/v1/status")
        #expect(post.status == 405)
        #expect(post.headers["Allow"] == "GET")
        #expect(await rig.send("GET", "/v1/apps/a/status").status == 405)
        #expect(await rig.send("PUT", "/v1/apps/a/announce", json: ["text": "x"]).status == 405)
    }

    @Test func putSetsAnAPIStatus() async {
        let rig = Rig()
        let response = await rig.send("PUT", "/v1/apps/com.hnc.Discord/status", json: [
            "state": "call", "flags": ["mic-off"], "prominence": "top", "image": "https://x.example/a.gif",
            "mode": "replace", "effect": "pulse", "color": "#FF3B30", "count": 2, "open": "discord://call",
        ])
        #expect(response.status == 204)
        let status = rig.center.status(of: "com.hnc.Discord", source: .api)
        #expect(status?.state == "call")
        #expect(status?.flags == ["mic-off"])
        #expect(status?.prominence == .top)
        #expect(status?.image == "https://x.example/a.gif")
        #expect(status?.mode == .replace)
        #expect(status?.effect == .pulse)
        #expect(status?.color == "#FF3B30")
        #expect(status?.count == 2)
        #expect(status?.open == "discord://call")
        #expect(status?.startedAt == rig.clock.now)
        #expect(status?.expiresAt == rig.clock.now.addingTimeInterval(30))

        #expect(await rig.send("DELETE", "/v1/apps/com.hnc.Discord/status").status == 204)
        #expect(rig.center.resolved.isEmpty)
        // Clearing nothing is fine too.
        #expect(await rig.send("DELETE", "/v1/apps/com.hnc.Discord/status").status == 204)
    }

    @Test func deleteTakesASource() async {
        let rig = Rig()
        let status = AppStatus(state: "x", startedAt: rig.clock.now)
        for source in StatusSource.allCases { rig.center.set(status, for: "a", source: source) }
        func delete(_ query: String?) async -> Int {
            await rig.router.handle(HTTPRequest(
                method: "DELETE", path: "/v1/apps/a/status", query: query,
                headers: ["Authorization": "Bearer secret-token"])).status
        }
        #expect(await delete("source=mic") == 400)
        #expect(await delete("source=nope") == 400)
        #expect(await delete("source=announce") == 204)
        #expect(rig.center.status(of: "a", source: .announce) == nil)
        #expect(rig.center.status(of: "a", source: .api) != nil)
        #expect(await delete(nil) == 204)
        #expect(rig.center.status(of: "a", source: .api) == nil)
        #expect(rig.center.status(of: "a", source: .mic) != nil)
    }

    @Test func ttlIsClamped() async {
        let rig = Rig()
        for (ttl, expected) in [(0.0, 1.0), (5, 5), (99_999, 3600)] {
            #expect(await rig.send("PUT", "/v1/apps/a/status", json: ["state": "x", "ttl": ttl]).status == 204)
            #expect(rig.center.status(of: "a", source: .api)?.expiresAt == rig.clock.now.addingTimeInterval(expected))
        }
    }

    @Test(arguments: [
        ("{}", "state is required"),
        (#"{"state": "  "}"#, "state is required"),
        (#"{"state": 3}"#, "state must be a string"),
        ("[1]", "body must be a JSON object"),
        ("nope", "body must be a JSON object"),
        (#"{"state": "x", "ttl": "long"}"#, "ttl must be a number"),
        (#"{"state": "x", "ttl": true}"#, "ttl must be a number"),
        (#"{"state": "x", "prominence": "huge"}"#, "prominence must be one of normal, keep, top"),
        (#"{"state": "x", "mode": "under"}"#, "mode must be one of over, replace"),
        (#"{"state": "x", "effect": "spin"}"#, "effect must be one of glow, pulse"),
        (#"{"state": "x", "image": "ftp://a/b.png"}"#, "image must be an http, https or file URL"),
        (#"{"state": "x", "image": "just text"}"#, "image must be an http, https or file URL"),
        (#"{"state": "x", "open": "example.com"}"#, "open must be a URL with a scheme"),
        (#"{"state": "x", "flags": ["a", 1]}"#, "flags must be a list of strings"),
        (#"{"state": "x", "count": -1}"#, "count must be a whole number of at least 0"),
        (#"{"state": "x", "count": 1.5}"#, "count must be a whole number of at least 0"),
    ])
    func invalidStatusBodies(body: String, message: String) async {
        let rig = Rig()
        let response = await rig.send("PUT", "/v1/apps/a/status", raw: body)
        #expect(response.status == 400)
        #expect(error(response) == message)
        #expect(rig.center.resolved.isEmpty)
    }

    @Test func longStatesBadColoursAndBadAppIDsAreRefused() async {
        let rig = Rig()
        let long = String(repeating: "s", count: 65)
        #expect(await rig.send("PUT", "/v1/apps/a/status", json: ["state": long]).status == 400)
        #expect(await rig.send("PUT", "/v1/apps/a/status", json: ["state": String(long.dropFirst())]).status == 204)
        let colour = await rig.send("PUT", "/v1/apps/a/status", json: ["state": "x", "color": "teal"])
        #expect(colour.status == 400)
        #expect(error(colour)?.hasPrefix("color must be #RRGGBB") == true)
        #expect(await rig.send("PUT", "/v1/apps/a/status", json: ["state": "x", "color": "green"]).status == 204)
        let plus = await rig.send("PUT", "/v1/apps/a+b/status", json: ["state": "x"])
        #expect(plus.status == 400)
        #expect(await rig.send("PUT", "/v1/apps/ /status", json: ["state": "x"]).status == 400)
    }

    @Test func getReportsResolvedStatuses() async throws {
        let rig = Rig()
        _ = await rig.send("PUT", "/v1/apps/b/status", json: ["state": "working"])
        rig.center.set(AppStatus(state: "call", prominence: .top, startedAt: rig.clock.now), for: "b", source: .mic)
        rig.center.set(AppStatus(state: "call", prominence: .top, startedAt: rig.clock.now), for: "a", source: .mic)
        let response = await rig.send("GET", "/v1/status")
        #expect(response.status == 200)
        #expect(response.headers["Content-Type"]?.hasPrefix("application/json") == true)
        let report = try StatusReport.decoder().decode(StatusReport.self, from: response.body)
        #expect(report.statuses.map(\.app) == ["a", "b"])
        #expect(report.statuses[1].sources == [.api, .mic])
        #expect(report.statuses[1].status.state == "working")
        #expect(report.statuses[1].status.prominence == .top)
    }

    @Test func announcementsGoToThePresenter() async {
        let rig = Rig()
        #expect(await rig.send("POST", "/v1/apps/a/announce", json: ["text": "Hello"]).status == 503)
        let presenter = FakePresenter()
        rig.router.announcementPresenter = presenter
        #expect(await rig.send("POST", "/v1/apps/a/announce", json: ["text": " Hello "]).status == 202)
        #expect(await rig.send("POST", "/v1/apps/b/announce", json: [
            "text": "Stretch", "seconds": 100, "open": "https://example.com/x",
        ]).status == 202)
        #expect(await rig.send("POST", "/v1/apps/c/announce", json: ["text": "Short", "seconds": 0]).status == 202)
        #expect(presenter.presented == [
            Announcement(appID: "a", text: "Hello", seconds: 8, open: nil),
            Announcement(appID: "b", text: "Stretch", seconds: 60, open: URL(string: "https://example.com/x")),
            Announcement(appID: "c", text: "Short", seconds: 1, open: nil),
        ])
        #expect(await rig.send("POST", "/v1/apps/a/announce", json: ["seconds": 3]).status == 400)
        #expect(await rig.send("POST", "/v1/apps/a/announce", json: ["text": String(repeating: "x", count: 501)]).status == 400)
        #expect(await rig.send("POST", "/v1/apps/a/announce", json: ["text": "x", "open": "nope"]).status == 400)
        #expect(await rig.send("POST", "/v1/apps/a+b/announce", json: ["text": "x"]).status == 400)
        #expect(presenter.presented.count == 3)
    }

    @Test func tokenFileIsCreatedPrivateAndReused() throws {
        let url = temporaryDirectory().appendingPathComponent("sub/api-token")
        #expect(APIToken.load(at: url) == nil)
        let token = try APIToken.loadOrCreate(at: url)
        #expect(token.count == 64)
        #expect(token.allSatisfy { $0.isHexDigit })
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        #expect(try APIToken.loadOrCreate(at: url) == token)
        #expect(APIToken.load(at: url) == token)
        #expect(APIToken.generate() != token)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        _ = try APIToken.loadOrCreate(at: url)
        let fixed = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        #expect(fixed?.intValue == 0o600)
    }

    @Test func serverAndRouterTalkOverLoopback() async throws {
        let rig = Rig()
        let server = LocalHTTPServer(port: 0)
        let router = rig.router
        try server.start { await router.handle($0) }
        defer { server.stop() }
        #expect(await waitUntil { server.port != nil })
        let port = Int(server.port ?? 0)
        // The CLI client blocks; run it off the main actor.
        let reply = await Task.detached {
            LocalAPIClient.send(
                method: "PUT", path: "/v1/apps/com.example/status",
                body: Data(#"{"state":"busy","prominence":"keep"}"#.utf8), port: port, token: "secret-token")
        }.value
        #expect((try? reply.get().status) == 204)
        #expect(rig.center.resolved["com.example"]?.prominence == .keep)
        let refused = await Task.detached {
            LocalAPIClient.send(method: "GET", path: "/v1/status", port: port, token: "nope")
        }.value
        #expect((try? refused.get().status) == 401)
    }
}
