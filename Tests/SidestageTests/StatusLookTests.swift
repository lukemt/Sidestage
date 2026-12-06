import AppKit
import Foundation
import ImageIO
import SidestageCore
import Testing
import UniformTypeIdentifiers

@testable import Sidestage

@MainActor
@Suite("StatusLook")
struct StatusLookTests {
    private let now = Date(timeIntervalSinceReferenceDate: 0)

    private func status(_ state: String, flags: [String] = [], count: Int? = nil, image: String? = nil,
                        effect: StatusEffect? = nil, color: String? = nil) -> AppStatus {
        AppStatus(state: state, flags: flags, image: image, effect: effect, color: color, count: count, startedAt: now)
    }

    @Test func builtInBadges() {
        #expect(StatusLook.builtInBadge(for: status("call")) == .symbol("mic.fill", .orange))
        #expect(StatusLook.builtInBadge(for: status("call", flags: ["mic-off"])) == .symbol("mic.slash.fill", .sound))
        #expect(StatusLook.builtInBadge(for: status("call", flags: ["mic-off", "deafened"])) == .symbol("headphones.slash", .gray))
        #expect(StatusLook.builtInBadge(for: status("call", flags: ["deafened"])) == .symbol("headphones.slash", .gray))
        #expect(StatusLook.builtInBadge(for: status("attention")) == .dot(.blue))
        #expect(StatusLook.builtInBadge(for: status("attention", color: "orange")) == .dot(.orange))
        #expect(StatusLook.builtInBadge(for: status("attention", count: 3)) == .count(3))
        #expect(StatusLook.builtInBadge(for: status("attention", count: 0)) == .dot(.blue))
        #expect(StatusLook.builtInBadge(for: status("working")) == .none)
        #expect(StatusLook.builtInBadge(for: status("unread", count: 4)) == .count(4))
    }

    /// Every symbol a built-in badge names exists on this system.
    @Test func builtInSymbolsExist() {
        let flagSets: [[String]] = [[], ["mic-off"], ["mic-off", "deafened"]]
        for flags in flagSets {
            guard case .symbol(let name, _) = StatusLook.builtInBadge(for: status("call", flags: flags)) else {
                Issue.record("call \(flags) has no symbol badge")
                continue
            }
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    @Test func colours() {
        #expect(StatusColor.parse("#FF0000") == StatusColor(red: 1, green: 0, blue: 0))
        #expect(StatusColor.parse("#00ff80")?.green == 1)
        #expect(StatusColor.parse(" Green ") == .green)
        #expect(StatusColor.parse("purple") == .purple)
        #expect(StatusColor.parse("grey") == .gray)
        #expect(StatusColor.parse("#12345") == nil)
        #expect(StatusColor.parse("#GG0000") == nil)
        #expect(StatusColor.parse("teal") == nil)
    }

    /// A resolver over a temporary Looks folder whose loader serves `served` links (others fail).
    private func resolver(served: [String: Data], calls: Calls = Calls()) -> (StatusLookResolver, URL) {
        let root = temporaryDirectory()
        let cache = StatusImageCache(loader: { url, _ in
            await calls.add(url.absoluteString)
            if url.isFileURL { return try Data(contentsOf: url) }
            guard let data = served[url.absoluteString] else { throw URLError(.fileDoesNotExist) }
            return data
        })
        return (StatusLookResolver(cache: cache, overridesRoot: root), root)
    }

    actor Calls {
        var links: [String] = []
        func add(_ link: String) { links.append(link) }
    }

    @Test func overrideBeatsImageBeatsBuiltIn() async throws {
        let gif = TestImages.make(type: .gif, delays: [0.1, 0.1])
        let png = TestImages.make(type: .png, delays: [0.1])
        let sent = "https://example.com/smoke.gif"
        let (resolver, root) = resolver(served: [sent: gif])

        // Unknown state, no image: nothing changes.
        #expect(resolver.look(for: status("working"), app: "A") == nil)
        // Built-in only.
        #expect(resolver.look(for: status("call"), app: "A")?.badge == .symbol("mic.fill", .orange))

        // The sent image: nothing while it loads (no badge flashing up), then its frames.
        let withImage = status("call", image: sent)
        #expect(resolver.look(for: withImage, app: "A") == nil)
        #expect(await waitUntil { resolver.cache.image(for: sent) != nil })
        let look = try #require(resolver.look(for: withImage, app: "A"))
        #expect(look.image?.key == sent)
        #expect(look.image?.frames.count == 2)
        #expect(look.badge == .none)

        // An override file wins.
        let folder = root.appendingPathComponent("A")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("call.png")
        try png.write(to: file)
        #expect(resolver.overrideFile(app: "A", state: "call") == file)
        _ = resolver.look(for: withImage, app: "A")
        #expect(await waitUntil { resolver.cache.image(for: file.absoluteString) != nil })
        #expect(resolver.look(for: withImage, app: "A")?.image?.key == file.absoluteString)
        // Other apps and states are not affected; parts that could leave the folder never match.
        #expect(resolver.overrideFile(app: "B", state: "call") == nil)
        #expect(resolver.overrideFile(app: "..", state: "call") == nil)
        #expect(resolver.overrideFile(app: "A", state: "../A/call") == nil)
    }

    @Test func aFailedImageFallsBackToTheBuiltInLook() async {
        let (resolver, _) = resolver(served: [:])
        let broken = status("attention", count: 2, image: "https://example.com/missing.png")
        #expect(resolver.look(for: broken, app: "A") == nil)
        #expect(await waitUntil {
            if case .failed = resolver.cache.entry(for: "https://example.com/missing.png") { return true }
            return false
        })
        #expect(resolver.look(for: broken, app: "A")?.badge == .count(2))
    }

    @Test func effectsAndTheirColours() {
        let (resolver, _) = resolver(served: [:])
        let glow = resolver.look(for: status("working", effect: .glow), app: "A")
        #expect(glow?.effect == .glow)
        #expect(glow?.effectColor == .accent)
        #expect(glow?.isAnimated == false)
        let pulse = resolver.look(for: status("working", effect: .pulse, color: "#00FF00"), app: "A")
        #expect(pulse?.effectColor == StatusColor(red: 0, green: 1, blue: 0))
        #expect(pulse?.isAnimated == true)
    }

    @Test func soundLightsSteadyYellowGreen() {
        let (resolver, _) = resolver(served: [:])
        let look = resolver.look(for: status("sound"), app: "A")
        #expect(look?.badge == .symbol("speaker.wave.2.fill", .sound))
        #expect(look?.effect == .glow)
        #expect(look?.effectColor == .sound)
        #expect(look?.isAnimated == false)
    }

    @Test func callLightsOrangeYellowGreenOrWhite() {
        let (resolver, _) = resolver(served: [:])
        let live = resolver.look(for: status("call"), app: "A")
        #expect(live?.effect == .pulse)
        #expect(live?.effectColor == .orange)
        let muted = resolver.look(for: status("call", flags: ["mic-off"]), app: "A")
        #expect(muted?.effect == .glow)
        #expect(muted?.effectColor == .sound)
        let deafened = resolver.look(for: status("call", flags: ["mic-off", "deafened"]), app: "A")
        #expect(deafened?.effect == .glow)
        #expect(deafened?.effectColor == .white)
    }
}

@MainActor
@Suite("StatusImageCache")
struct StatusImageCacheTests {
    @Test func decodesEveryFrameOfAGIFAndAnAPNG() throws {
        for type in [UTType.gif, UTType.png] {
            let data = TestImages.make(type: type, delays: [0.05, 0.25])
            let animation = try #require(StatusImageCache.decode(data, key: "k"))
            #expect(animation.frames.count == 2, "\(type)")
            #expect(animation.delays.map { ($0 * 100).rounded() / 100 } == [0.05, 0.25], "\(type)")
        }
        let still = try #require(StatusImageCache.decode(TestImages.make(type: .png, delays: [0.1]), key: "s"))
        #expect(still.frames.count == 1)
        #expect(StatusImageCache.decode(Data("not an image".utf8), key: "x") == nil)
    }

    @Test func frameDelaysAndTiming() {
        #expect(StatusImageCache.frameDelay([:]) == 0.1)
        let tiny: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.001]]
        #expect(StatusImageCache.frameDelay(tiny) == 0.02)
        let unclamped: [CFString: Any] = [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: 0.1, kCGImagePropertyGIFUnclampedDelayTime: 0.04,
        ]]
        #expect(StatusImageCache.frameDelay(unclamped) == 0.04)
        let image = TestImages.square(shade: 0)
        let animation = StatusAnimation(key: "k", frames: [image, image], delays: [0.1, 0.3])
        #expect(animation.frameIndex(at: 0.05) == 0)
        #expect(animation.frameIndex(at: 0.2) == 1)
        #expect(animation.frameIndex(at: 0.45) == 0)
        #expect(animation.frameIndex(at: 0.79) == 1)
    }

    @Test func tooLargeImagesFail() async {
        let cache = StatusImageCache(loader: { _, _ in Data(count: StatusImageCache.maxBytes + 1) })
        var loads = 0
        cache.onLoad = { loads += 1 }
        #expect(cache.entry(for: "https://example.com/big.gif") == .loading)
        #expect(await waitUntil { loads == 1 })
        if case .failed = cache.entry(for: "https://example.com/big.gif") {} else {
            Issue.record("expected a failure")
        }
    }

    @Test func failuresAreRememberedForAMinute() async {
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let cache = StatusImageCache(
            loader: { _, _ in count.n += 1; throw URLError(.badServerResponse) }, now: { now })
        let link = "https://example.com/x.png"
        _ = cache.image(for: link)
        #expect(await waitUntil { if case .failed = cache.entry(for: link) { return true }; return false })
        for _ in 0..<5 { #expect(cache.image(for: link) == nil) }
        #expect(count.n == 1)
        now = now.addingTimeInterval(61)
        #expect(cache.entry(for: link) == .loading)
        #expect(await waitUntil { count.n == 2 })
    }

    @Test func unsupportedLinksFailWithoutLoading() {
        let cache = StatusImageCache(loader: { _, _ in Issue.record("no load expected"); return Data() })
        if case .failed = cache.entry(for: "ftp://example.com/a.png") {} else { Issue.record("expected failure") }
        if case .failed = cache.entry(for: "not a url at all") {} else { Issue.record("expected failure") }
    }

    @Test func fileLinksLoadWithTheDefaultLoader() async throws {
        let file = temporaryDirectory().appendingPathComponent("a.gif")
        try TestImages.make(type: .gif, delays: [0.1, 0.2, 0.3]).write(to: file)
        let cache = StatusImageCache()
        _ = cache.image(for: file.absoluteString)
        #expect(await waitUntil { cache.image(for: file.absoluteString) != nil })
        #expect(cache.image(for: file.absoluteString)?.frames.count == 3)
    }
}
