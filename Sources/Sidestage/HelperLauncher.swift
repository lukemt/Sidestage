// Rule 27: Sidestage starts the programs in its two Helpers folders, keeps them running and
// stops them on quit. It knows nothing about what they do; they talk to the local API.

import Foundation

/// One program to run.
struct HelperProgram: Equatable {
    var name: String
    var url: URL
}

enum HelperScan {
    /// `Contents/Helpers` in the app bundle, then `Helpers` in the Application Support folder.
    static func defaultFolders(bundle: Bundle = .main) -> [URL] {
        [
            bundle.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/Sidestage/Helpers", isDirectory: true),
        ]
    }

    /// Every executable regular file (symbolic links followed) in `folders`, by name. A program
    /// in a later folder replaces one with the same name in an earlier folder. Hidden files,
    /// folders and missing folders are skipped.
    static func programs(in folders: [URL], fileManager: FileManager = .default) -> [HelperProgram] {
        var byName: [String: HelperProgram] = [:]
        for folder in folders {
            guard let names = try? fileManager.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names where !name.hasPrefix(".") {
                let url = folder.appendingPathComponent(name)
                let resolved = url.resolvingSymlinksInPath()
                var isFolder: ObjCBool = false
                guard fileManager.fileExists(atPath: resolved.path, isDirectory: &isFolder), !isFolder.boolValue,
                      fileManager.isExecutableFile(atPath: resolved.path)
                else { continue }
                byName[name] = HelperProgram(name: name, url: url)
            }
        }
        return byName.values.sorted { $0.name < $1.name }
    }
}

/// How long to wait before starting a helper again after it exited: `initial` doubling up to
/// `maximum`; a run of at least `resetAfter` seconds counts as healthy and starts over.
struct HelperRestartPolicy: Equatable {
    var initial: TimeInterval = 5
    var maximum: TimeInterval = 300
    var resetAfter: TimeInterval = 60

    /// The delay after an exit; `previous` is the delay used before the run that just ended.
    func delay(previous: TimeInterval?, ranFor: TimeInterval) -> TimeInterval {
        guard let previous, ranFor < resetAfter else { return initial }
        return min(max(previous, initial) * 2, maximum)
    }
}

@MainActor
final class HelperLauncher {
    private struct Running {
        var program: HelperProgram
        var process: Process?
        var startedAt: Date
        /// The delay used before this run; nil for the first start.
        var lastDelay: TimeInterval?
        var restart: DispatchWorkItem?
    }

    let folders: [URL]
    let policy: HelperRestartPolicy
    private let log: (String) -> Void
    private var helpers: [String: Running] = [:]
    private var stopped = false

    init(
        folders: [URL] = HelperScan.defaultFolders(),
        policy: HelperRestartPolicy = HelperRestartPolicy(),
        log: @escaping (String) -> Void = { Log.shared.write($0) }
    ) {
        self.folders = folders
        self.policy = policy
        self.log = log
    }

    /// Process ids of the helpers running now, by name.
    var runningPIDs: [String: Int32] {
        helpers.compactMapValues { entry in
            guard let process = entry.process, process.isRunning else { return nil }
            return process.processIdentifier
        }
    }

    func start() {
        stopped = false
        for program in HelperScan.programs(in: folders) where helpers[program.name] == nil {
            helpers[program.name] = Running(program: program, process: nil, startedAt: Date())
            launch(program.name, verb: "start")
        }
    }

    /// Sends SIGTERM to every helper and starts none again.
    func stop() {
        stopped = true
        for (name, entry) in helpers {
            entry.restart?.cancel()
            if let process = entry.process, process.isRunning {
                log("HELPER stop name=\(name) pid=\(process.processIdentifier)")
                process.terminate()
            }
        }
        helpers.removeAll()
    }

    private func launch(_ name: String, verb: String) {
        guard !stopped, var entry = helpers[name] else { return }
        let process = Process()
        process.executableURL = entry.program.url
        process.arguments = []
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            let signalled = finished.terminationReason == .uncaughtSignal
            let pid = finished.processIdentifier
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.exited(name, pid: pid, status: status, signalled: signalled, process: finished)
                }
            }
        }
        entry.startedAt = Date()
        entry.restart = nil
        do {
            try process.run()
            entry.process = process
            helpers[name] = entry
            log("HELPER \(verb) name=\(name) pid=\(process.processIdentifier) path=\(entry.program.url.path)")
        } catch {
            entry.process = nil
            helpers[name] = entry
            log("HELPER \(verb) name=\(name) failed: \(error.localizedDescription)")
            scheduleRestart(name, ranFor: 0)
        }
    }

    private func exited(_ name: String, pid: Int32, status: Int32, signalled: Bool, process: Process) {
        guard !stopped, let entry = helpers[name], entry.process === process else { return }
        let ranFor = Date().timeIntervalSince(entry.startedAt)
        let statusText = signalled ? "signal-\(status)" : String(status)
        let delay = scheduleRestart(name, ranFor: ranFor)
        log("HELPER exit name=\(name) pid=\(pid) status=\(statusText) ran=\(Int(ranFor))s restart-in=\(Int(delay))s")
    }

    @discardableResult
    private func scheduleRestart(_ name: String, ranFor: TimeInterval) -> TimeInterval {
        guard var entry = helpers[name] else { return 0 }
        let delay = policy.delay(previous: entry.lastDelay, ranFor: ranFor)
        entry.lastDelay = delay
        entry.process = nil
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.launch(name, verb: "restart") }
        }
        entry.restart = work
        helpers[name] = entry
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        return delay
    }
}
