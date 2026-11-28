import AppKit
import Testing
@testable import Sidestage

@MainActor
@Suite("IconCache")
struct IconCacheTests {
    private func makeCache() -> IconCache { IconCache(scaleProvider: { 2 }) }

    @Test func rasterisesAtDisplayScale() {
        let image = makeCache().icon(for: "com.apple.finder", size: 48)
        #expect(image.size == NSSize(width: 48, height: 48))
        let rep = image.representations.first as? NSBitmapImageRep
        #expect(rep?.pixelsWide == 96)
        #expect(rep?.pixelsHigh == 96)
    }

    @Test func cachesByIdentity() {
        let cache = makeCache()
        let a = cache.icon(for: "com.apple.finder", size: 48)
        #expect(cache.icon(for: "com.apple.finder", size: 48) === a)
        #expect(cache.icon(for: "com.apple.finder", size: 32) !== a)
        cache.removeAll()
        #expect(cache.icon(for: "com.apple.finder", size: 48) !== a)
    }

    @Test func unknownAppsGetGenericIcon() {
        let cache = makeCache()
        #expect(cache.icon(for: "com.example.does-not-exist", size: 48).size == NSSize(width: 48, height: 48))
        #expect(cache.icon(for: "pid:999999", size: 48).size == NSSize(width: 48, height: 48))
    }
}
