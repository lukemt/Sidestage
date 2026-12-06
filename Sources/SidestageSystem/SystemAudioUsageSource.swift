// Which apps hold the microphone and which play sound (rule 25, spikes S10 and S12). CoreAudio
// lists one process object per audio client with `kAudioProcessPropertyIsRunningInput` and
// `...IsRunningOutput`; no permission is needed. Audio is
// often run by a helper (`com.hnc.Discord.helper.Renderer`), so each pid is mapped to the regular
// app it belongs to by walking up the parent chain. Polled on a main-queue timer.

import AppKit
import CoreAudio
import SidestageCore

/// One CoreAudio process object.
public struct AudioProcessReading: Sendable, Hashable {
    public var pid: pid_t
    /// Bundle id CoreAudio reports for the process (may be a helper's, may be empty).
    public var bundleID: String
    public var isRunningInput: Bool
    public var isRunningOutput: Bool

    public init(pid: pid_t, bundleID: String, isRunningInput: Bool, isRunningOutput: Bool = false) {
        self.pid = pid
        self.bundleID = bundleID
        self.isRunningInput = isRunningInput
        self.isRunningOutput = isRunningOutput
    }
}

@MainActor
public final class SystemAudioUsageSource: AudioUsageSource {
    /// Every audio process object right now.
    public typealias Reader = @MainActor () -> [AudioProcessReading]
    /// The app id of the regular app a pid belongs to, or nil.
    public typealias Resolver = @MainActor (pid_t) -> AppID?
    /// The apps playing sound, with a browser replaced by its web apps that play (see
    /// `attributeToWebApps`).
    public typealias Refiner = @MainActor (Set<AppID>) -> Set<AppID>

    private let pollInterval: TimeInterval
    private let reader: Reader
    private let resolver: Resolver
    private let refineOutput: Refiner
    private var handler: (@MainActor (AudioUsage) -> Void)?
    private var timer: DispatchSourceTimer?
    private var last: AudioUsage?

    public init(
        pollInterval: TimeInterval = 1.0,
        reader: @escaping Reader = SystemAudioUsageSource.readAudioProcesses,
        resolver: @escaping Resolver = SystemAudioUsageSource.owningAppID(of:),
        refineOutput: Refiner? = nil
    ) {
        self.refineOutput = refineOutput ?? SystemAudioUsageSource.liveRefiner()
        self.pollInterval = pollInterval
        self.reader = reader
        self.resolver = resolver
    }

    public func start(_ handler: @escaping @MainActor (AudioUsage) -> Void) {
        stop()
        self.handler = handler
        poll()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.poll() }
        }
        source.resume()
        timer = source
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        handler = nil
        last = nil
    }

    /// One fresh reading, without notifying anyone.
    public func currentUsage() -> AudioUsage {
        var usage = Self.usage(in: reader(), resolve: resolver)
        usage.output = refineOutput(usage.output)
        return usage
    }

    private func poll() {
        guard let handler else { return }
        let current = currentUsage()
        guard current != last else { return }
        func names(_ apps: Set<AppID>) -> String {
            apps.isEmpty ? "nobody" : apps.sorted().joined(separator: ", ")
        }
        if current.input != last?.input { SystemLog.log("mic: \(names(current.input))") }
        if current.output != last?.output { SystemLog.log("sound: \(names(current.output))") }
        last = current
        handler(current)
    }

    // MARK: Pure helpers

    /// App ids for the processes running input and for those running output. Each pid is
    /// resolved once per reading; nothing is kept across readings, so a reused pid is never
    /// mapped to its old app.
    nonisolated static func usage(in readings: [AudioProcessReading], resolve: (pid_t) -> AppID?) -> AudioUsage {
        var resolved: [pid_t: AppID?] = [:]
        var result = AudioUsage()
        for reading in readings where reading.isRunningInput || reading.isRunningOutput {
            let appID: AppID?
            if let cached = resolved[reading.pid] {
                appID = cached
            } else {
                appID = resolve(reading.pid)
                resolved[reading.pid] = appID
            }
            guard let appID else { continue }
            if reading.isRunningInput { result.input.insert(appID) }
            if reading.isRunningOutput { result.output.insert(appID) }
        }
        return result
    }

    /// A Chromium browser plays the sound of its installed web apps (`<browser id>.app.<hash>`,
    /// each a regular app of its own) itself. For a browser in `output` that has web apps
    /// running, `audible` says which of the browser and its web apps have a window marked as
    /// playing: those stand in for the browser. With none marked the browser stays (a
    /// background tab, an unknown language, no permission). While `audible` cannot say yet
    /// (nil) the browser is left out, so it does not light up for a moment before its web app.
    nonisolated static func attributeToWebApps(
        _ output: Set<AppID>, runningApps: [AppID: pid_t], audible: ([pid_t]) -> Set<pid_t>?
    ) -> Set<AppID> {
        var result = output
        for browser in output.sorted() {
            let prefix = browser + ".app."
            var family = runningApps.filter { $0.key.hasPrefix(prefix) }
            guard !family.isEmpty else { continue }
            family[browser] = runningApps[browser]
            guard let playing = audible(family.values.sorted()) else {
                result.remove(browser)
                continue
            }
            let marked = family.filter { playing.contains($0.value) }.keys
            guard !marked.isEmpty else { continue }
            result.remove(browser)
            result.formUnion(marked)
        }
        return result
    }

    /// Live refiner: running regular apps, the mark read from the web apps' windows.
    public static func liveRefiner() -> Refiner {
        let probe = WebAppAudioProbe()
        return { output in
            guard !output.isEmpty || probe.wantsStaleReading else { return output }
            var running: [AppID: pid_t] = [:]
            for (pid, app) in AppIdentity.eligibleAppsByPID() { running[AppIdentity.appID(for: app)] = pid }
            let result = attributeToWebApps(output, runningApps: running, audible: { probe.audible(among: $0) })
            if probe.wantsStaleReading { probe.readStale(among: webAppFamilies(running).sorted()) }
            return result
        }
    }

    /// The pids of all web apps with a running browser, and of those browsers.
    nonisolated static func webAppFamilies(_ runningApps: [AppID: pid_t]) -> Set<pid_t> {
        var result = Set<pid_t>()
        for (id, pid) in runningApps {
            guard let range = id.range(of: ".app."), let browser = runningApps[String(id[..<range.lowerBound])]
            else { continue }
            result.formUnion([pid, browser])
        }
        return result
    }

    /// Walks from `pid` up the parent chain (at most `maxHops` parents) to the first process
    /// that is a regular app and returns its id. Nil when the chain reaches launchd, loops, runs
    /// out, or passes through `ownPID` (Sidestage's own processes never count).
    nonisolated static func owningAppID(
        of pid: pid_t, ownPID: pid_t, maxHops: Int = 8,
        parent: (pid_t) -> pid_t?, regularAppID: (pid_t) -> AppID?
    ) -> AppID? {
        var current = pid
        var seen = Set<pid_t>()
        for _ in 0...maxHops {
            guard current > 1, current != ownPID, seen.insert(current).inserted else { return nil }
            if let appID = regularAppID(current) { return appID }
            guard let next = parent(current) else { return nil }
            current = next
        }
        return nil
    }

    // MARK: Live lookups

    /// Live resolver: parent chain via sysctl, regular apps via NSRunningApplication.
    public static func owningAppID(of pid: pid_t) -> AppID? {
        owningAppID(
            of: pid, ownPID: AppIdentity.ownPID,
            parent: parentPID(of:),
            regularAppID: { pid in
                guard let app = NSRunningApplication(processIdentifier: pid),
                      app.activationPolicy == .regular, !app.isTerminated
                else { return nil }
                return AppIdentity.appID(for: app)
            })
    }

    /// Parent pid from the kernel's process table, nil when the process is gone.
    nonisolated static func parentPID(of pid: pid_t) -> pid_t? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }

    /// Live reader: every CoreAudio process object with its pid, bundle id and input state.
    nonisolated public static func readAudioProcesses() -> [AudioProcessReading] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        return readObjectList(system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
            guard let pid = readPID(object) else { return nil }
            return AudioProcessReading(
                pid: pid,
                bundleID: readString(object, kAudioProcessPropertyBundleID) ?? "",
                isRunningInput: (readUInt32(object, kAudioProcessPropertyIsRunningInput) ?? 0) != 0,
                isRunningOutput: (readUInt32(object, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0)
        }
    }

    nonisolated private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static func readObjectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var addr = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    nonisolated private static func readUInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    nonisolated private static func readPID(_ object: AudioObjectID) -> pid_t? {
        var addr = address(kAudioProcessPropertyPID)
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    nonisolated private static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else {
            return nil
        }
        return value.takeRetainedValue() as String
    }
}
