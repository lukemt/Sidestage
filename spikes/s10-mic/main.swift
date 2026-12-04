// Spike S10: which process is using the microphone / the camera?
// Build: swiftc -O main.swift -o s10
// Run:   ./s10            one reading
//        ./s10 watch      print every change (listener + 1 s poll as cross-check)
import AppKit
import CoreAudio
import CoreMediaIO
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

// Camera: CoreMediaIO only says that a device is running somewhere, not who runs it.
func cameraReadings() -> [(name: String, running: Bool)] {
    var addr = CMIOObjectPropertyAddress(
        mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
        mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
        mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    var size: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0
    else { return [] }
    var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    guard
        CMIOObjectGetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &devices) == 0
    else { return [] }
    return devices.map { device in
        var running: UInt32 = 0
        var runAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var runUsed: UInt32 = 0
        CMIOObjectGetPropertyData(
            device, &runAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &runUsed, &running)
        var nameAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOObjectPropertyName),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var name: Unmanaged<CFString>?
        var nameUsed: UInt32 = 0
        CMIOObjectGetPropertyData(
            device, &nameAddr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &nameUsed, &name)
        return (name?.takeRetainedValue() as String? ?? "camera \(device)", running != 0)
    }
}

func stamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
}

func summary(_ readings: [ProcessReading]) -> String {
    let active = readings.filter(\.input)
    if active.isEmpty { return "mic: nobody" }
    return "mic: "
        + active.map { "\($0.bundleID.isEmpty ? "?" : $0.bundleID)[pid \($0.pid), app \(owningApp($0.pid))]" }
        .joined(separator: ", ")
}

func cameraSummary() -> String {
    let running = cameraReadings().filter(\.running).map(\.name)
    return running.isEmpty ? "camera: off" : "camera: " + running.joined(separator: ", ")
}

let watch = CommandLine.arguments.contains("watch")

if !watch {
    let readings = readProcesses()
    print("process objects: \(readings.count)")
    for reading in readings.sorted(by: { $0.pid < $1.pid }) {
        print(
            "  pid \(reading.pid)  in=\(reading.input ? 1 : 0) out=\(reading.output ? 1 : 0)  "
                + "\(reading.bundleID.isEmpty ? "?" : reading.bundleID)  app=\(owningApp(reading.pid))  "
                + "devices=\(reading.inputDevices)")
    }
    print(summary(readings))
    for camera in cameraReadings() { print("camera \(camera.name): running=\(camera.running)") }
    exit(0)
}

// Watch mode: does CoreAudio notify on a change, or do we have to poll?
setvbuf(stdout, nil, _IOLBF, 0)
var listened = Set<AudioObjectID>()
var last = ""

func report(_ source: String) {
    let line = summary(readProcesses()) + " | " + cameraSummary()
    if line != last {
        last = line
        print("\(stamp()) [\(source)] \(line)")
    }
}

func attachListeners() {
    for object in readArray(system, kAudioHardwarePropertyProcessObjectList) where !listened.contains(object) {
        listened.insert(object)
        var addr = address(kAudioProcessPropertyIsRunningInput)
        AudioObjectAddPropertyListenerBlock(object, &addr, DispatchQueue.main) { _, _ in
            print("\(stamp()) [listener] IsRunningInput changed on object \(object)")
            report("listener")
        }
    }
}

var listAddr = address(kAudioHardwarePropertyProcessObjectList)
AudioObjectAddPropertyListenerBlock(system, &listAddr, DispatchQueue.main) { _, _ in
    print("\(stamp()) [listener] process list changed")
    attachListeners()
    report("listener")
}
attachListeners()
report("start")
Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in report("poll") }
RunLoop.main.run()
