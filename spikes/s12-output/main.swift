// Spike S12: which app has audio output running, and does that follow what can be heard?
// Build: swiftc -O main.swift -o s12
// Run:   ./s12            print every change of the apps running output or input (0.25 s poll)
// Helpers copied from spikes/s10-mic.
import AppKit
import CoreAudio
import Foundation

func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
}

func readArray(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
    var addr = address(selector)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

func readUInt32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
    var addr = address(selector)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
    return value
}

func readPID(_ object: AudioObjectID) -> pid_t? {
    var addr = address(kAudioProcessPropertyPID)
    var value: pid_t = 0
    var size = UInt32(MemoryLayout<pid_t>.size)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr else { return nil }
    return value
}

func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr, let value else {
        return nil
    }
    return value.takeRetainedValue() as String
}

struct ProcessReading: Hashable {
    var object: AudioObjectID
    var pid: pid_t
    var bundleID: String
    var input: Bool
    var output: Bool
    var inputDevices: [String]
}

let system = AudioObjectID(kAudioObjectSystemObject)

func deviceName(_ device: AudioObjectID) -> String {
    readString(device, kAudioObjectPropertyName) ?? "device \(device)"
}

func readProcesses() -> [ProcessReading] {
    readArray(system, kAudioHardwarePropertyProcessObjectList).compactMap { object in
        guard let pid = readPID(object) else { return nil }
        let input = (readUInt32(object, kAudioProcessPropertyIsRunningInput) ?? 0) != 0
        let output = (readUInt32(object, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0
        let devices = readArray(object, kAudioProcessPropertyDevices).map(deviceName)
        return ProcessReading(
            object: object, pid: pid,
            bundleID: readString(object, kAudioProcessPropertyBundleID) ?? "",
            input: input, output: output, inputDevices: devices)
    }
}

/// The regular app a helper process belongs to: walk up the parent chain until a pid is an
/// NSRunningApplication with a regular activation policy.
func owningApp(_ pid: pid_t) -> String {
    var current = pid
    for _ in 0..<8 {
        if let app = NSRunningApplication(processIdentifier: current),
            app.activationPolicy == .regular, let id = app.bundleIdentifier
        {
            return id
        }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, current]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { break }
        let parent = info.kp_eproc.e_ppid
        if parent <= 1 { break }
        current = parent
    }
    return "-"
}


func stamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
}

func apps(_ readings: [ProcessReading], _ flag: KeyPath<ProcessReading, Bool>) -> String {
    let names = Set(readings.filter { $0[keyPath: flag] }.map { reading -> String in
        let app = owningApp(reading.pid)
        return app == "-" ? "(\(reading.bundleID.isEmpty ? "pid \(reading.pid)" : reading.bundleID))" : app
    })
    return names.isEmpty ? "nobody" : names.sorted().joined(separator: ", ")
}

setvbuf(stdout, nil, _IOLBF, 0)
var last = ""
func report() {
    let readings = readProcesses()
    let line = "out: \(apps(readings, \.output)) | in: \(apps(readings, \.input))"
    if line != last {
        last = line
        print("\(stamp()) \(line)")
    }
}
report()
Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in report() }
RunLoop.main.run()
