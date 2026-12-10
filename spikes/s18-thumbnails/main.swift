// Spike S18: can the windows of every Space be captured as images, and at what cost?
// Build: swiftc -O main.swift -o s18      Run: ./s18 [--request] [--save <dir>]
//
// For every real window on every Space (the inventory filter of DESIGN.md) it tries two ways:
//   hw  - the private CGSHWCaptureWindowList, with a few option sets
//   sck - ScreenCaptureKit: SCScreenshotManager with a desktop-independent window filter
// and prints per window: where it is (current / other desktop / full screen, on screen,
// minimized), whether an image came back, its size, whether it has content (distinct colours
// in a 32 x 32 reduction) and the time taken. It also reports whether Screen Recording is
// granted, whether SLSIsScreenWatcherPresent turned true during either way (rule 28 would tint
// the strip), and whether window titles (kCGWindowName) are readable on other Spaces.
//
// Found (macOS 26.7.3, Stage Manager on, 26 windows on two desktops and a full-screen Space,
// Screen Recording granted to the terminal):
// - What has an image: the windows of the active stage and of the parked stages Stage Manager
//   shows, on the desktop being shown and on every other one, and a full-screen window.
//   Windows of overflow stages (parked, but not shown by Stage Manager) come back fully
//   transparent or not at all, whatever the call. Minimized windows were not measured.
// - CGWindowListCreateImage (retired from the SDK in macOS 15, the symbol is still exported)
//   is the only call that returns the parked windows: at the size Stage Manager draws them
//   (181 x 154 pt, 362 x 308 px at best resolution). About 16 ms a window.
// - CGSHWCaptureWindowList returns the active stages and the full-screen window only, about
//   20 ms a window; with bit 19 it gives the parked windows at full size but transparent.
// - ScreenCaptureKit returns the same windows as the private call, in about 50 ms each after
//   105 ms for the shareable content; the parked ones fail with -3811 or are transparent.
// - SLSIsScreenWatcherPresent stayed false through all of them.
// - With the permission kCGWindowName is set for the windows of every Space (26 of 26).
//
// --request       asks for the Screen Recording permission (the terminal's, for a command-line run)
// --wait-desktop  waits until a desktop is shown (not a full-screen Space) before measuring
// --matrix        tries single option bits and CGWindowListCreateImage instead
// --save          writes every image as PNG into <dir>

import AppKit
import Foundation
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)
_ = NSApplication.shared

let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
func sym<T>(_ name: String, _: T.Type) -> T? {
    guard let p = dlsym(skylight, name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else {
        print("missing \(name)")
        return nil
    }
    return unsafeBitCast(p, to: T.self)
}

typealias CID = Int32
let mainConnection = sym("CGSMainConnectionID", (@convention(c) () -> CID).self)
let getActiveSpace = sym("CGSGetActiveSpace", (@convention(c) (CID) -> UInt64).self)
let copySpaces = sym("CGSCopyManagedDisplaySpaces", (@convention(c) (CID) -> Unmanaged<CFArray>?).self)
let copyWindows = sym(
    "CGSCopyWindowsWithOptionsAndTags",
    (@convention(c) (CID, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>)
        -> Unmanaged<CFArray>?).self)
let queryWindows = sym("SLSWindowQueryWindows", (@convention(c) (CID, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self)
let queryResultCopyWindows = sym(
    "SLSWindowQueryResultCopyWindows", (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self)
let iteratorAdvance = sym("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self)
let iteratorWindowID = sym("SLSWindowIteratorGetWindowID", (@convention(c) (CFTypeRef) -> UInt32).self)
let iteratorPID = sym("SLSWindowIteratorGetPID", (@convention(c) (CFTypeRef) -> Int32).self)
let iteratorLevel = sym("SLSWindowIteratorGetLevel", (@convention(c) (CFTypeRef) -> Int32).self)
let iteratorParent = sym("SLSWindowIteratorGetParentID", (@convention(c) (CFTypeRef) -> UInt32).self)
let iteratorTags = sym("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self)
let iteratorAttributes = sym("SLSWindowIteratorGetAttributes", (@convention(c) (CFTypeRef) -> UInt64).self)
let isWatcherPresent = sym("SLSIsScreenWatcherPresent", (@convention(c) () -> Bool).self)
/// CFArray of CGImage, one per window that could be captured.
let hwCapture = sym(
    "CGSHWCaptureWindowList",
    (@convention(c) (CID, UnsafeMutablePointer<UInt32>, UInt32, UInt32) -> Unmanaged<CFArray>?).self)

guard let mainConnection, let copySpaces, let copyWindows, let queryWindows, let queryResultCopyWindows,
      let iteratorAdvance, let iteratorWindowID, let iteratorPID, let iteratorLevel, let iteratorParent,
      let iteratorTags, let iteratorAttributes
else { exit(1) }
let cid = mainConnection()

let arguments = Array(CommandLine.arguments.dropFirst())
let saveDirectory = arguments.firstIndex(of: "--save").flatMap { index in
    arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1]) : nil
}
if arguments.contains("--request") { print("request: \(CGRequestScreenCaptureAccess())") }
let granted = CGPreflightScreenCaptureAccess()
print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
print("screen recording granted: \(granted)")

// MARK: Windows of every Space

struct Window {
    var id: UInt32
    var pid: Int32
    var app: String
    var place: String
    var minimized: Bool
    var onScreen = false
    var bounds = CGRect.zero
    var title: String?
}

func ids(space: UInt64, options: UInt32) -> [UInt32] {
    var set: UInt64 = 0
    var clear: UInt64 = 0
    let array = copyWindows(cid, 0, [NSNumber(value: space)] as CFArray, options, &set, &clear)?
        .takeRetainedValue() as? [NSNumber]
    return (array ?? []).map(\.uint32Value)
}

struct Row { var pid: Int32; var level: Int32; var parent: UInt32; var tags: UInt64; var attributes: UInt64 }
func rows(_ ids: [UInt32]) -> [UInt32: Row] {
    guard !ids.isEmpty,
          let result = queryWindows(cid, ids.map { NSNumber(value: $0) } as CFArray, Int32(ids.count))?
            .takeRetainedValue(),
          let iterator = queryResultCopyWindows(result)?.takeRetainedValue()
    else { return [:] }
    var out: [UInt32: Row] = [:]
    while iteratorAdvance(iterator) {
        out[iteratorWindowID(iterator)] = Row(
            pid: iteratorPID(iterator), level: iteratorLevel(iterator), parent: iteratorParent(iterator),
            tags: iteratorTags(iterator), attributes: iteratorAttributes(iterator))
    }
    return out
}

func spaceList() -> [[String: Any]] { copySpaces(cid)?.takeRetainedValue() as? [[String: Any]] ?? [] }
if arguments.contains("--wait-desktop") {
    func onDesktop() -> Bool {
        let active = getActiveSpace?(cid) ?? 0
        return spaceList().flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.contains {
            ($0["id64"] as? NSNumber)?.uint64Value == active && $0["type"] as? Int == 0
        }
    }
    while !onDesktop() { sleep(2) }
    // Let the Space switch and the stage animation end.
    sleep(3)
}
let activeSpace = getActiveSpace?(cid) ?? 0
let displays = spaceList()
var windows: [Window] = []
var seen = Set<UInt32>()
var desktop = 0
let ownPID = ProcessInfo.processInfo.processIdentifier
for display in displays {
    for space in display["Spaces"] as? [[String: Any]] ?? [] {
        guard let id = (space["id64"] as? NSNumber)?.uint64Value, let type = space["type"] as? Int else { continue }
        if type == 4 {
            guard let wid = (space["fs_wid"] as? NSNumber)?.uint32Value, seen.insert(wid).inserted else { continue }
            let pid = (space["pid"] as? NSNumber)?.int32Value ?? 0
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
            windows.append(Window(id: wid, pid: pid, app: name, place: "fullscreen", minimized: false))
            continue
        }
        guard type == 0 else { continue }
        desktop += 1
        let visible = ids(space: id, options: 0x2)
        let all = ids(space: id, options: 0x7)
        let info = rows(Array(Set(visible + all)))
        for wid in all where !seen.contains(wid) {
            guard let row = info[wid], row.level == 0, row.parent == 0, row.tags & 0x1 != 0,
                  row.attributes & 0x2 != 0 || row.tags & 0x0400_0000_0000_0000 != 0, row.pid != ownPID,
                  let app = NSRunningApplication(processIdentifier: row.pid), app.activationPolicy == .regular
            else { continue }
            seen.insert(wid)
            windows.append(Window(
                id: wid, pid: row.pid, app: app.localizedName ?? "?",
                place: id == activeSpace ? "current" : "desktop\(desktop)",
                minimized: !visible.contains(wid)))
        }
    }
}

let cgInfo = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
var cgByID: [UInt32: [String: Any]] = [:]
for entry in cgInfo {
    if let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value { cgByID[number] = entry }
}
for index in windows.indices {
    guard let entry = cgByID[windows[index].id] else { continue }
    windows[index].onScreen = entry[kCGWindowIsOnscreen as String] as? Bool ?? false
    windows[index].title = entry[kCGWindowName as String] as? String
    if let rect = (entry[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) {
        windows[index].bounds = rect
    }
}
print("windows: \(windows.count) on \(desktop) desktops, active space \(activeSpace)")

// MARK: Measuring

/// Distinct colours (4 bits a channel) in a 32 x 32 reduction: 1 for a blank image.
func colours(_ image: CGImage) -> Int {
    let side = 32
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    guard let context = CGContext(
        data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return 0 }
    context.interpolationQuality = .low
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    var distinct = Set<UInt32>()
    for index in stride(from: 0, to: pixels.count, by: 4) {
        distinct.insert(
            UInt32(pixels[index] >> 4) << 12 | UInt32(pixels[index + 1] >> 4) << 8
                | UInt32(pixels[index + 2] >> 4) << 4 | UInt32(pixels[index + 3] >> 4))
    }
    if distinct.count == 1 { blankColour = Array(pixels[0..<4]) }
    return distinct.count
}
/// The colour (RGBA, premultiplied) of the last image that was a single colour.
nonisolated(unsafe) var blankColour: [UInt8] = []

func save(_ image: CGImage, _ name: String) {
    guard let saveDirectory else { return }
    try? FileManager.default.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    try? data?.write(to: saveDirectory.appendingPathComponent(name + ".png"))
}

func describe(_ image: CGImage?, _ ms: Double) -> String {
    guard let image else { return String(format: "none %5.1fms", ms) }
    let count = colours(image)
    let blank = count == 1 ? " rgba=\(blankColour)" : ""
    return String(format: "%4dx%-4d c=%-3d %5.1fms", image.width, image.height, count, ms) + blank
}

/// Whether the screen watcher flag was seen true since the last `reset`.
final class Watcher: @unchecked Sendable {
    private let lock = NSLock()
    private var seenTrue = false
    private var running = true
    func start() {
        Thread.detachNewThread { [self] in
            while true {
                lock.lock()
                let go = running
                if isWatcherPresent?() == true { seenTrue = true }
                lock.unlock()
                if !go { return }
                usleep(5000)
            }
        }
    }
    func reset() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let was = seenTrue
        seenTrue = false
        return was
    }
    func stop() { lock.lock(); running = false; lock.unlock() }
}
let watcher = Watcher()
print("watcher before: \(isWatcherPresent?() ?? false)")
watcher.start()

func label(_ window: Window) -> String {
    let state = window.minimized ? "minimized" : window.onScreen ? "onscreen" : "offscreen"
    let name = String(window.app.prefix(14)).padding(toLength: 14, withPad: " ", startingAt: 0)
    let place = window.place.padding(toLength: 10, withPad: " ", startingAt: 0)
    let size = "\(Int(window.bounds.width))x\(Int(window.bounds.height))".padding(toLength: 9, withPad: " ", startingAt: 0)
    return "\(String(window.id).padding(toLength: 6, withPad: " ", startingAt: 0)) \(name) \(place) \(state.padding(toLength: 9, withPad: " ", startingAt: 0)) \(size)"
}

// --matrix: every window against single option bits and the retired CGWindowListCreateImage.
if arguments.contains("--matrix"), let hwCapture {
    let createImage = sym(
        "CGWindowListCreateImage", (@convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?).self)
    let sets: [UInt32] = [0, 1 << 8, 1 << 9, 1 << 11, 1 << 19, 1 << 8 | 1 << 19, 1 << 9 | 1 << 19, 1 << 9 | 1 << 11]
    print("\n== matrix: colours per hw option set \(sets.map { "0x" + String($0, radix: 16) }), then CGWindowListCreateImage (nominal | best)")
    for window in windows {
        var cells: [String] = []
        for options in sets {
            var id = window.id
            let image = (hwCapture(cid, &id, 1, options)?.takeRetainedValue() as? [CGImage])?.first
            cells.append(image.map { "\(colours($0))" } ?? "-")
        }
        // List option 1 << 3: this window only. Image options: 1 << 0 ignore framing, 1 << 4 nominal.
        for imageOptions in [UInt32(1 << 0 | 1 << 4), UInt32(1 << 0 | 1 << 3)] {
            let image = createImage?(CGRect.null, 1 << 3, window.id, imageOptions)?.takeRetainedValue()
            cells.append(image.map { "\($0.width)x\($0.height):\(colours($0))" } ?? "-")
        }
        print("\(label(window)) \(cells.joined(separator: " "))")
    }
    watcher.stop()
    exit(0)
}

// The private call. Options seen in use elsewhere: bit 8 best resolution, bit 9 nominal
// resolution, bit 11 ignore the global clip shape, bit 19 full size (not the Stage Manager one).
let optionSets: [(String, UInt32)] = [
    ("nominal", 1 << 9 | 1 << 11),
    ("nominal+full", 1 << 9 | 1 << 11 | 1 << 19),
    ("best+full", 1 << 8 | 1 << 11 | 1 << 19),
]
if let hwCapture {
    for (name, options) in optionSets {
        print("\n== hw \(name) (options 0x\(String(options, radix: 16)))")
        var total = 0.0
        for window in windows {
            var id = window.id
            let start = Date()
            let images = hwCapture(cid, &id, 1, options)?.takeRetainedValue() as? [CGImage]
            let ms = Date().timeIntervalSince(start) * 1000
            total += ms
            print("\(label(window)) \(describe(images?.first, ms))")
            if let image = images?.first { save(image, "hw-\(name)-\(window.id)") }
        }
        print(String(format: "total %.1fms, watcher seen: %@", total, String(watcher.reset())))
    }
} else {
    print("\nCGSHWCaptureWindowList missing")
}

// The retired public call (unavailable in the SDK since macOS 15, the symbol is still there).
// List option 1 << 3: this window only. Image options: 1 << 0 ignore framing, 1 << 3 best
// resolution, 1 << 4 nominal resolution.
if let createImage = sym(
    "CGWindowListCreateImage", (@convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?).self)
{
    for (name, options) in [("nominal", UInt32(1 << 0 | 1 << 4)), ("best", UInt32(1 << 0 | 1 << 3))] {
        print("\n== cg \(name)")
        var total = 0.0
        for window in windows {
            let start = Date()
            let image = createImage(CGRect.null, 1 << 3, window.id, options)?.takeRetainedValue()
            let ms = Date().timeIntervalSince(start) * 1000
            total += ms
            print("\(label(window)) \(describe(image, ms))")
            if let image { save(image, "cg-\(name)-\(window.id)") }
        }
        print(String(format: "total %.1fms, watcher seen: %@", total, String(watcher.reset())))
    }
}

// ScreenCaptureKit.
print("\n== sck")
do {
    let start = Date()
    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
    print(String(format: "shareable content: %d windows %.1fms", content.windows.count, Date().timeIntervalSince(start) * 1000))
    let byID = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
    var total = 0.0
    for window in windows {
        guard let target = byID[window.id] else {
            print("\(label(window)) not listed")
            continue
        }
        let configuration = SCStreamConfiguration()
        let scale = min(1, 640 / max(target.frame.width, 1))
        configuration.width = max(1, Int(target.frame.width * scale))
        configuration.height = max(1, Int(target.frame.height * scale))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let begin = Date()
        var image: CGImage?
        var failure = ""
        do {
            image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
        } catch {
            failure = " \((error as NSError).domain) \((error as NSError).code)"
        }
        let ms = Date().timeIntervalSince(begin) * 1000
        total += ms
        print("\(label(window)) \(describe(image, ms))\(failure)")
        if let image { save(image, "sck-\(window.id)") }
    }
    print(String(format: "total %.1fms, watcher seen: %@", total, String(watcher.reset())))
} catch {
    print("shareable content failed: \(error)")
}
usleep(300_000)
print("watcher after: \(isWatcherPresent?() ?? false), seen late: \(watcher.reset())")
watcher.stop()

// Titles.
print("\n== titles (kCGWindowName)")
for place in Set(windows.map(\.place)).sorted() {
    let here = windows.filter { $0.place == place }
    let titled = here.filter { !($0.title ?? "").isEmpty }.count
    print("\(place): \(titled) of \(here.count) titled")
}
