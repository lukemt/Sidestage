import Foundation
import Testing

@testable import Sidestage

@Suite("Helpers")
struct HelperScanTests {
    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sidestage-helpers-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ name: String, in folder: URL, executable: Bool = true, script: String = "#!/bin/sh\nexit 0\n") throws {
        let url = folder.appendingPathComponent(name)
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
    }

    @Test func scanFindsExecutablesAndUserFolderWins() throws {
        let bundled = folder()
        let user = folder()
        defer {
            try? FileManager.default.removeItem(at: bundled)
            try? FileManager.default.removeItem(at: user)
        }
        try write("sidestage-discord", in: bundled)
        try write("other", in: bundled)
        try write("notes.txt", in: bundled, executable: false)
        try write(".hidden", in: bundled)
        try FileManager.default.createDirectory(at: bundled.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try write("sidestage-discord", in: user)
        try FileManager.default.createSymbolicLink(
            at: user.appendingPathComponent("linked"), withDestinationURL: bundled.appendingPathComponent("other"))
        let missing = bundled.appendingPathComponent("does-not-exist")

        let programs = HelperScan.programs(in: [missing, bundled, user])
        #expect(programs.map(\.name) == ["linked", "other", "sidestage-discord"])
        #expect(programs.first { $0.name == "sidestage-discord" }?.url == user.appendingPathComponent("sidestage-discord"))
        #expect(programs.first { $0.name == "other" }?.url == bundled.appendingPathComponent("other"))
        #expect(HelperScan.programs(in: [missing]).isEmpty)
    }

    @Test func defaultFolders() {
        let folders = HelperScan.defaultFolders(bundle: Bundle(path: "/Applications/X.app") ?? .main)
        #expect(folders.count == 2)
        #expect(folders[0].path.hasSuffix("/Contents/Helpers"))
        #expect(folders[1].path.hasSuffix("/Library/Application Support/Sidestage/Helpers"))
    }

    @Test func restartBackoff() {
        let policy = HelperRestartPolicy()
        #expect(policy.delay(previous: nil, ranFor: 1) == 5)
        var delays: [TimeInterval] = []
        var previous: TimeInterval?
        for _ in 0..<9 {
            let delay = policy.delay(previous: previous, ranFor: 2)
            delays.append(delay)
            previous = delay
        }
        #expect(delays == [5, 10, 20, 40, 80, 160, 300, 300, 300])
        // A run of a minute or more starts over.
        #expect(policy.delay(previous: 300, ranFor: 60) == 5)
        #expect(policy.delay(previous: 300, ranFor: 59) == 300)
    }

    /// A helper that exits at once is started again with growing delays; stop() ends it all.
    @MainActor @Test func launcherRestartsAndStops() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("quitter", in: dir, script: "#!/bin/sh\nexit 3\n")
        try write("sleeper", in: dir, script: "#!/bin/sh\nexec sleep 30\n")
        let lines = Lines()
        let launcher = HelperLauncher(
            folders: [dir], policy: HelperRestartPolicy(initial: 0.05, maximum: 0.2, resetAfter: 60),
            log: { lines.add($0) })
        launcher.start()
        #expect(await waitUntil { lines.all.filter { $0.hasPrefix("HELPER restart name=quitter") }.count >= 2 })
        #expect(lines.all.contains { $0.hasPrefix("HELPER exit name=quitter") && $0.contains("status=3") })
        #expect(lines.all.contains { $0.hasPrefix("HELPER start name=sleeper pid=") })
        let sleeper = try #require(launcher.runningPIDs["sleeper"])

        launcher.stop()
        #expect(await waitUntil { kill(sleeper, 0) != 0 })
        let count = lines.all.count
        try await Task.sleep(for: .milliseconds(400))
        #expect(lines.all.count == count)
        #expect(!lines.all.contains { $0.hasPrefix("HELPER exit name=sleeper") })
    }
}

private final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    var all: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines
    }
}
