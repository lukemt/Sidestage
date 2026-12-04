import Foundation
import Testing
@testable import SidestageCore

private let discord = "com.hnc.Discord"
private let teams = "com.microsoft.teams2"
private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func status(
    _ state: String, _ prominence: StatusProminence = .normal, start: TimeInterval = 0,
    expires: TimeInterval? = nil
) -> AppStatus {
    AppStatus(state: state, prominence: prominence, startedAt: at(start), expiresAt: expires.map(at))
}

@Suite struct StatusBookTests {
    // Rule 19.
    @Test func apiWinsOverAnnounceWinsOverMic() {
        var book = StatusBook()
        book.set(status("call", .top), for: discord, source: .mic)
        #expect(book.resolved()[discord]?.state == "call")
        book.set(status("attention", .keep), for: discord, source: .announce)
        #expect(book.resolved()[discord]?.state == "attention")
        book.set(status("streaming"), for: discord, source: .api)
        #expect(book.resolved()[discord]?.state == "streaming")
        book.clear(app: discord, source: .api)
        #expect(book.resolved()[discord]?.state == "attention")
    }

    @Test func prominenceIsTheHighestAndStartTheEarliestOfAllSources() {
        var book = StatusBook()
        book.set(status("call", .top, start: 10), for: discord, source: .mic)
        book.set(status("muted", .normal, start: 20), for: discord, source: .api)
        let resolved = book.resolved()[discord]
        #expect(resolved?.state == "muted")
        #expect(resolved?.prominence == .top)
        #expect(resolved?.startedAt == at(10))
        #expect(StatusProminence.normal < .keep && StatusProminence.keep < .top)
    }

    @Test func appsAreIndependent() {
        var book = StatusBook()
        book.set(status("call", .top), for: discord, source: .mic)
        book.set(status("call", .keep), for: teams, source: .mic)
        #expect(book.resolved().mapValues(\.prominence) == [discord: .top, teams: .keep])
        let cleared = book.clear(app: discord)
        let clearedAgain = book.clear(app: discord)
        let clearedMissingSource = book.clear(app: teams, source: .api)
        #expect(cleared && !clearedAgain && !clearedMissingSource)
        #expect(Array(book.resolved().keys) == [teams])
        book.clear(app: teams, source: .mic)
        #expect(book.isEmpty && book.resolved().isEmpty)
    }

    @Test func emptyAppIDIsIgnored() {
        var book = StatusBook()
        book.set(status("x"), for: "", source: .api)
        #expect(book.isEmpty)
    }

    @Test func pruneDropsExpiredEntriesOnly() {
        var book = StatusBook()
        book.set(status("call", .top, expires: 30), for: discord, source: .mic)
        book.set(status("busy", expires: 10), for: discord, source: .api)
        book.set(status("attention", .keep), for: teams, source: .announce)
        #expect(book.nextExpiry == at(10))
        let early = book.prune(now: at(9))
        #expect(!early)
        // Expiry is inclusive: at `expiresAt` the status no longer counts.
        let onTime = book.prune(now: at(10))
        #expect(onTime)
        #expect(book.status(of: discord, source: .api) == nil)
        #expect(book.resolved()[discord]?.state == "call")
        #expect(book.nextExpiry == at(30))
        let late = book.prune(now: at(100))
        #expect(late)
        #expect(book.entries[discord] == nil)
        // No expiry: stays until cleared.
        #expect(book.nextExpiry == nil)
        #expect(book.resolved()[teams]?.state == "attention")
        let never = book.prune(now: .distantFuture)
        #expect(!never)
    }

    @Test func refreshWithTheSameStateKeepsTheStart() {
        var book = StatusBook()
        book.set(status("call", .top, start: 0, expires: 30), for: discord, source: .mic)
        book.set(status("call", .top, start: 25, expires: 55), for: discord, source: .mic)
        let refreshed = book.status(of: discord, source: .mic)
        #expect(refreshed?.startedAt == at(0))
        #expect(refreshed?.expiresAt == at(55))
        // A new state is a new status.
        book.set(status("idle", .normal, start: 40), for: discord, source: .mic)
        #expect(book.status(of: discord, source: .mic)?.startedAt == at(40))
        // Another source does not count as a refresh.
        book.set(status("idle", .normal, start: 50), for: discord, source: .api)
        #expect(book.status(of: discord, source: .api)?.startedAt == at(50))
    }

    @Test func statusRoundTripsAsJSON() throws {
        var original = status("call", .top, start: 0, expires: 30)
        original.flags = ["mic-off"]
        original.mode = .replace
        original.effect = .pulse
        original.count = 3
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(AppStatus.self, from: data) == original)
        #expect(String(decoding: try JSONEncoder().encode(StatusProminence.keep), as: UTF8.self) == #""keep""#)
    }
}
