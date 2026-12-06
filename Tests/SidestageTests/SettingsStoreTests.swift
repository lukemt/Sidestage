import Foundation
import SidestageCore
import Testing

@testable import Sidestage

@Suite("SettingsStore")
@MainActor
struct SettingsStoreTests {
    /// A fresh directory per test; the settings file itself lives inside it.
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func testLog(_ url: URL) -> Log {
        Log(fileURL: url.deletingLastPathComponent().appendingPathComponent("test.log"))
    }

    private func settingsURL(in directory: URL) -> URL {
        directory.appendingPathComponent("settings.json")
    }

    @Test func missingFileYieldsDefaultsAndCreatesNothing() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)

        let store = SettingsStore(fileURL: url, log: testLog(url))

        #expect(store.settings == SidestageSettings.default)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func roundTripPersistsAcrossStores() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)

        let first = SettingsStore(fileURL: url, log: testLog(url))
        first.settings.maxRecent = 9
        first.settings.background = .plain

        let second = SettingsStore(fileURL: url, log: testLog(url))
        #expect(second.settings.maxRecent == 9)
        #expect(second.settings.background == .plain)
    }

    @Test func garbageFileYieldsDefaultsAndIsLeftUntouchedUntilChange() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = settingsURL(in: dir)
        let garbage = Data("{ this is not json".utf8)
        try garbage.write(to: url)

        let store = SettingsStore(fileURL: url, log: testLog(url))
        #expect(store.settings == SidestageSettings.default)
        #expect(try Data(contentsOf: url) == garbage)

        store.settings.maxRecent = 7
        let rewritten = try Data(contentsOf: url)
        #expect(rewritten != garbage)
        #expect(SettingsStore(fileURL: url, log: testLog(url)).settings.maxRecent == 7)
    }

    @Test func readOnlyStoreNeverWrites() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)

        let store = SettingsStore(fileURL: url, readOnly: true, log: testLog(url))
        store.settings.maxRecent = 9
        store.pin(ItemKey("app.a"))

        // In memory the change applies, but nothing is written or created.
        #expect(store.settings.maxRecent == 9)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func equalAssignmentDoesNotNotifyOrWrite() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)

        let store = SettingsStore(fileURL: url, log: testLog(url))
        var calls = 0
        store.onChange = { _ in calls += 1 }

        store.settings = store.settings

        #expect(calls == 0)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func changesNotifyOnceEach() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        var calls = 0
        store.onChange = { _ in calls += 1 }
        let a = ItemKey("app.a")
        let b = ItemKey("app.b")
        let c = ItemKey("app.c")

        store.pin(a)
        #expect(calls == 1)
        store.pin(b)
        #expect(calls == 2)
        store.pin(c)
        #expect(calls == 3)
        store.unpin(c)
        #expect(calls == 4)
        store.movePinned(a, after: b)
        #expect(calls == 5)
        store.movePinned(a, before: b)
        #expect(calls == 6)
        #expect(store.pinnedKeys == [a, b])
    }

    @Test func pinOrderAndMovesProduceExpectedKeys() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        let a = ItemKey("app.a")
        let b = ItemKey("app.b")
        let c = ItemKey("app.c")

        store.pin(a)
        store.pin(b)
        store.pin(c)
        #expect(store.pinnedKeys == [a, b, c])
        #expect(store.isPinned(b))

        store.movePinned(c, before: a)
        #expect(store.pinnedKeys == [c, a, b])

        store.movePinned(a, after: b)
        #expect(store.pinnedKeys == [c, b, a])

        store.movePinned(b, before: b)
        #expect(store.pinnedKeys == [c, b, a])

        store.movePinned(c, after: a)
        #expect(store.pinnedKeys == [b, a, c])
    }

    @Test func pinningTwiceIsNoOp() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        var calls = 0
        store.onChange = { _ in calls += 1 }
        let a = ItemKey("app.a")

        store.pin(a)
        store.pin(a)

        #expect(store.pinnedKeys == [a])
        #expect(calls == 1)
    }

    // MARK: Fixed order (rule 11)

    @MainActor
    private final class FakeDock: DockAppsSource {
        var ids: [AppID]
        var reads = 0
        init(_ ids: [AppID]) { self.ids = ids }
        func persistentAppIDs() -> [AppID] {
            reads += 1
            return ids
        }
    }

    @Test func seedsFromTheDockOnce() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = settingsURL(in: dir)
        try Data(#"{"pinnedRanks":[{"key":"pin","rank":1}]}"#.utf8).write(to: url)
        let dock = FakeDock(["d1", "pin", "d2"])

        let first = SettingsStore(fileURL: url, log: testLog(url), dock: dock)
        #expect(first.settings.order == [ItemKey("pin"), ItemKey("d1"), ItemKey("d2")])
        #expect(first.settings.orderSeeded)
        // Stored at once; the Dock is not asked again.
        dock.ids = ["other"]
        let second = SettingsStore(fileURL: url, log: testLog(url), dock: dock)
        #expect(second.settings.order == [ItemKey("pin"), ItemKey("d1"), ItemKey("d2")])
        #expect(dock.reads == 1)
    }

    @Test func withoutADockNothingIsSeeded() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        #expect(store.settings.order.isEmpty && !store.settings.orderSeeded)
    }

    @Test func saveOrderWritesWithoutNotifying() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)
        let store = SettingsStore(fileURL: url, log: testLog(url))
        var changes = 0
        store.onChange = { _ in changes += 1 }
        store.addObserver { _ in changes += 1 }

        store.saveOrder([ItemKey("a"), ItemKey("b")])
        #expect(changes == 0)
        #expect(SettingsStore(fileURL: url, log: testLog(url)).settings.order == [ItemKey("a"), ItemKey("b")])
        // Other changes are announced as before.
        store.settings.largeCount = 3
        #expect(changes == 2)
    }

    @Test func setPinSetsChangesAndRemoves() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        let key = ItemKey("a")
        store.setPin(key, .small)
        #expect(store.settings.pins == [key: .small])
        store.setPin(key, .large)
        #expect(store.settings.pins == [key: .large])
        store.setPin(key, nil)
        #expect(store.settings.pins.isEmpty)
    }
}
