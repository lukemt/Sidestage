import Foundation
import Testing

@testable import Sidestage

@Suite("StatusCommand")
struct StatusCommandTests {
    private func parse(_ line: [String]) -> CLIRequest? {
        try? StatusCommand.parse(line).get()
    }

    private func failure(_ line: [String]) -> String? {
        if case .failure(let error) = StatusCommand.parse(line) { return error.message }
        return nil
    }

    @Test func setStatusWithEveryOption() throws {
        let request = parse([
            "status", "com.hnc.Discord", "call", "--flag", "mic-off", "--flag", "muted",
            "--prominence", "top", "--ttl", "45", "--image", "file:///tmp/a.gif", "--mode", "replace",
            "--effect", "pulse", "--color", "#ff0000", "--count", "3", "--open", "discord://x",
        ])
        let expected = StatusRequestBody(
            state: "call", flags: ["mic-off", "muted"], prominence: "top", ttl: 45,
            image: "file:///tmp/a.gif", mode: "replace", effect: "pulse", color: "#ff0000", count: 3,
            open: "discord://x")
        #expect(request == .setStatus(app: "com.hnc.Discord", expected))
        #expect(request?.method == "PUT")
        #expect(request?.path == "/v1/apps/com.hnc.Discord/status")
        let body = try #require(request?.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["state"] as? String == "call")
        #expect(json["flags"] as? [String] == ["mic-off", "muted"])
        #expect(json["ttl"] as? Double == 45)
    }

    @Test func minimalStatusSendsOnlyTheState() throws {
        let request = parse(["status", "a", "working"])
        #expect(request == .setStatus(app: "a", StatusRequestBody(state: "working")))
        let body = try #require(request?.body)
        #expect(String(decoding: body, as: UTF8.self) == #"{"state":"working"}"#)
    }

    @Test func clearListAndAnnounce() {
        #expect(parse(["status", "a", "--clear"]) == .clearStatus(app: "a"))
        #expect(parse(["status", "a", "--clear"])?.method == "DELETE")
        #expect(parse(["status", "a", "--clear"])?.path == "/v1/apps/a/status")
        #expect(parse(["status", "a", "--clear", "--source", "announce"]) == .clearStatus(app: "a", source: "announce"))
        #expect(parse(["status", "a", "--clear", "--source", "announce"])?.path == "/v1/apps/a/status?source=announce")
        #expect(parse(["status", "a", "--clear", "--source", "mic"]) == nil)
        #expect(parse(["status", "a", "x", "--source", "api"]) == nil)
        #expect(parse(["status", "--list"]) == .list)
        #expect(parse(["status", "--list"])?.path == "/v1/status")
        #expect(parse(["announce", "a", "Do a little exercise", "--seconds", "5", "--open", "https://x.example"])
            == .announce(app: "a", AnnounceRequestBody(text: "Do a little exercise", seconds: 5, open: "https://x.example")))
        #expect(parse(["announce", "a", "hi"])?.path == "/v1/apps/a/announce")
        #expect(parse(["status", "--help"]) == .help)
    }

    @Test func appIDsAreOneEncodedSegment() {
        #expect(parse(["status", "a/b c", "x"])?.path == "/v1/apps/a%2Fb%20c/status")
    }

    @Test func mistakesAreReported() {
        #expect(failure(["status"]) == "missing app id")
        #expect(failure(["status", "a"]) == "missing state")
        #expect(failure(["status", "a", "b", "c"]) == "too many arguments")
        #expect(failure(["status", "a", "b", "--ttl"]) == "--ttl needs a value")
        #expect(failure(["status", "a", "b", "--ttl", "soon"]) == "--ttl must be a number")
        #expect(failure(["status", "a", "b", "--count", "1.5"]) == "--count must be a whole number")
        #expect(failure(["status", "a", "b", "--bogus"]) == "unknown option --bogus")
        #expect(failure(["status", "a", "b", "--seconds", "3"]) == "--seconds not allowed here")
        #expect(failure(["status", "a", "--clear", "--ttl", "3"]) == "--clear takes only the app id and --source")
        #expect(failure(["status", "a", "--list"]) == "--list takes no other arguments")
        #expect(failure(["announce", "a"]) == "missing app id or text")
        #expect(failure(["announce", "a", "two", "words"]) == "too many arguments (quote the text)")
        #expect(failure(["announce", "a", "x", "--ttl", "3"]) == "--ttl not allowed here")
    }
}
