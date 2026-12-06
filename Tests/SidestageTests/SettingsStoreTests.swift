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
        first.settings.largeCount = 9
        first.settings.background = .plain

        let second = SettingsStore(fileURL: url, log: testLog(url))
        #expect(second.settings.largeCount == 9)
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

        store.settings.largeCount = 7
        let rewritten = try Data(contentsOf: url)
        #expect(rewritten != garbage)
        #expect(SettingsStore(fileURL: url, log: testLog(url)).settings.largeCount == 7)
    }

    @Test func readOnlyStoreNeverWrites() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = settingsURL(in: dir)

        let store = SettingsStore(fileURL: url, readOnly: true, log: testLog(url))
        store.settings.largeCount = 9
        store.setPin(ItemKey("app.a"), .small)

        // In memory the change applies, but nothing is written or created.
        #expect(store.settings.largeCount == 9)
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

    @Test func pinChangesNotifyOnceEach() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        var calls = 0
        store.onChange = { _ in calls += 1 }
        let a = ItemKey("app.a")

        store.setPin(a, .small)
        #expect(calls == 1)
        // The same pin again changes nothing.
        store.setPin(a, .small)
        #expect(calls == 1)
        store.setPin(a, .large)
        #expect(calls == 2)
        store.setPin(a, nil)
        #expect(calls == 3)
        store.setPin(a, nil)
        #expect(calls == 3)
    }

    @Test func pinnedKeysAreListedInTheOrderOfTheStrip() {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: settingsURL(in: dir))
        let (a, b, c, z) = (ItemKey("app.a"), ItemKey("app.b"), ItemKey("app.c"), ItemKey("app.z"))
        store.saveOrder([c, a, b])
        for key in [a, z, b, c] { store.setPin(key, .small) }
        // A pinned key without a place yet comes last.
        #expect(store.pinnedKeys == [c, a, b, z])
        store.setPin(a, nil)
        #expect(store.pinnedKeys == [c, b, z])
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
