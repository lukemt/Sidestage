// Which apps hold the microphone (rule 25, spike S10). CoreAudio lists one process object per
// audio client with `kAudioProcessPropertyIsRunningInput`; no permission is needed. Audio is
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

    public init(pid: pid_t, bundleID: String, isRunningInput: Bool) {
        self.pid = pid
        self.bundleID = bundleID
        self.isRunningInput = isRunningInput
    }
}

@MainActor
public final class SystemMicrophoneUsageSource: MicrophoneUsageSource {
    /// Every audio process object right now.
    public typealias Reader = @MainActor () -> [AudioProcessReading]
    /// The app id of the regular app a pid belongs to, or nil.
    public typealias Resolver = @MainActor (pid_t) -> AppID?

    private let pollInterval: TimeInterval
    private let reader: Reader
    private let resolver: Resolver
    private var handler: (@MainActor (Set<AppID>) -> Void)?
    private var timer: DispatchSourceTimer?
    private var last: Set<AppID>?

    public init(
        pollInterval: TimeInterval = 1.0,
        reader: @escaping Reader = SystemMicrophoneUsageSource.readAudioProcesses,
        resolver: @escaping Resolver = SystemMicrophoneUsageSource.owningAppID(of:)
    ) {
        self.pollInterval = pollInterval
        self.reader = reader
        self.resolver = resolver
    }

    public func start(_ handler: @escaping @MainActor (Set<AppID>) -> Void) {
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
    public func currentAppIDs() -> Set<AppID> {
        Self.appIDs(holdingInputIn: reader(), resolve: resolver)
    }

    private func poll() {
        guard let handler else { return }
        let current = currentAppIDs()
        guard current != last else { return }
        SystemLog.log("mic: \(current.isEmpty ? "nobody" : current.sorted().joined(separator: ", "))")
        last = current
        handler(current)
    }

    // MARK: Pure helpers

    /// App ids for the processes running input. Each pid is resolved once per reading; nothing
    /// is kept across readings, so a reused pid is never mapped to its old app.
    nonisolated static func appIDs(holdingInputIn readings: [AudioProcessReading], resolve: (pid_t) -> AppID?) -> Set<AppID> {
        var resolved: [pid_t: AppID?] = [:]
        var result = Set<AppID>()
        for reading in readings where reading.isRunningInput {
            let appID: AppID?
            if let cached = resolved[reading.pid] {
                appID = cached
            } else {
                appID = resolve(reading.pid)
                resolved[reading.pid] = appID
            }
            if let appID { result.insert(appID) }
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
                isRunningInput: (readUInt32(object, kAudioProcessPropertyIsRunningInput) ?? 0) != 0)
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
