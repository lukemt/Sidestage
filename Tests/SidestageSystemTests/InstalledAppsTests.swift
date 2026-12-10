import Foundation
import SidestageCore
import Testing
@testable import SidestageSystem

@Suite("Installed apps")
struct InstalledAppsTests {
    /// A folder to scan, removed again when the test ends.
    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sidestage-apps-" + UUID().uuidString)
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }

        /// Makes an app bundle with this bundle identifier at `path` below the folder.
        @discardableResult
        func app(_ path: String, id: String?) throws -> URL {
            let bundle = url.appendingPathComponent(path)
            let contents = bundle.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            var info: [String: Any] = ["CFBundlePackageType": "APPL"]
            if let id { info["CFBundleIdentifier"] = id }
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            return bundle
        }
    }

    @Test func findsAppsInTheFolderAndOneLevelBelowSortedByName() throws {
        let folder = try Folder()
        try folder.app("Zebra.app", id: "test.zebra")
        try folder.app("apple.app", id: "test.apple")
        try folder.app("Utilities/Console.app", id: "test.console")
        // Two levels down is not an installed app, nor is a bundle inside another.
        try folder.app("Utilities/Deep/Hidden.app", id: "test.hidden")
        try folder.app("Zebra.app/Contents/Helpers/Helper.app", id: "test.helper")
        let apps = InstalledApps.scan(folders: [folder.url], extraApps: [], isOffered: { _ in true })
        #expect(apps.map(\.appID) == ["test.apple", "test.console", "test.zebra"])
        #expect(apps.map(\.name) == ["apple", "Console", "Zebra"])
    }

    @Test func aBundleIdentifierCountsOnceAndTheFirstFolderWins() throws {
        let first = try Folder()
        let second = try Folder()
        let kept = try first.app("Notes.app", id: "test.notes")
        try second.app("Notes Copy.app", id: "test.notes")
        try second.app("Other.app", id: "test.other")
        let apps = InstalledApps.scan(folders: [first.url, second.url], extraApps: [], isOffered: { _ in true })
        #expect(apps.map(\.appID) == ["test.notes", "test.other"])
        #expect(apps.first?.url.lastPathComponent == kept.lastPathComponent)
    }

    @Test func extraAppsAreAddedAndBundlesWithoutIdentifierLeftOut() throws {
        let folder = try Folder()
        let elsewhere = try Folder()
        try folder.app("Nameless.app", id: nil)
        let finder = try elsewhere.app("Finder.app", id: "test.finder")
        let apps = InstalledApps.scan(folders: [folder.url], extraApps: [finder], isOffered: { _ in true })
        #expect(apps.map(\.appID) == ["test.finder"])
    }

    @Test func appsTheSystemDoesNotOfferAreLeftOut() throws {
        let folder = try Folder()
        try folder.app("Notes.app", id: "test.notes")
        try folder.app("Boot Camp Assistant.app", id: "test.bootcamp")
        let apps = InstalledApps.scan(folders: [folder.url], extraApps: [], isOffered: { $0 != "test.bootcamp" })
        #expect(apps.map(\.appID) == ["test.notes"])
    }

    @Test func aMissingFolderIsEmpty() {
        let missing = URL(fileURLWithPath: "/nonexistent-" + UUID().uuidString)
        #expect(InstalledApps.scan(folders: [missing], extraApps: [], isOffered: { _ in true }).isEmpty)
    }
}
