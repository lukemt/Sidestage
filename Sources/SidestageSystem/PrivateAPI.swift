// Every private symbol Sidestage uses is declared in this file and only here (DESIGN.md
// "Architecture"). Each symbol is resolved once with dlsym and is optional: a missing symbol
// disables the feature that needs it and never crashes. Prototypes are written by hand from
// the behaviour verified in spikes/panel and spikes/s3-inventory on macOS 26.
//
// One symbol here is not private but retired: `CGWindowListCreateImage` left the SDK with
// macOS 15 and is still exported (spike S18). It is resolved the same way.
//
// Callers use the safe wrappers below (they own all CoreFoundation memory management); the
// raw function pointers are internal and should not be needed outside this file.

import AppKit
import ApplicationServices
import Darwin
import SidestageCore

/// Window-server connection id (`CGSConnectionID`).
typealias CGSConnectionID = Int32

/// Memory layout of a Carbon `ProcessSerialNumber` (two 32-bit halves).
struct ProcessSerialNumberValue: Hashable {
    var high: UInt32 = 0
    var low: UInt32 = 0
}

/// One row of an `SLSWindowQueryWindows` result.
struct WindowServerRow: Hashable {
    var windowID: WindowID
    var pid: pid_t
    var level: Int32
    var parentID: WindowID
    var tags: UInt64
    var attributes: UInt64
}

public enum PrivateAPI {
    // MARK: Option values (spike-verified)

    /// `CGSCopyWindowsWithOptionsAndTags` option: visible (non-minimized) windows of a Space.
    static let spaceWindowsVisible: UInt32 = 0x2
    /// `CGSCopyWindowsWithOptionsAndTags` option: also minimized windows (spike S3/S8).
    static let spaceWindowsIncludingMinimized: UInt32 = 0x7
    /// `_SLPSSetFrontProcessWithOptions` mode: user-generated activation of one window.
    static let frontProcessUserGenerated: UInt32 = 0x200
    /// `CGSManagedDisplaySpaces` Space `type` of a normal desktop.
    static let spaceTypeUser = 0
    /// `CGSManagedDisplaySpaces` Space `type` of a full-screen app Space.
    static let spaceTypeFullscreen = 4

    // MARK: Prototypes

    typealias MainConnectionIDFn = @convention(c) () -> CGSConnectionID
    typealias IsScreenWatcherPresentFn = @convention(c) () -> Bool
    typealias GetActiveSpaceFn = @convention(c) (CGSConnectionID) -> UInt64
    typealias CopyManagedDisplaySpacesFn = @convention(c) (CGSConnectionID) -> Unmanaged<CFArray>?
    typealias CopyWindowsWithOptionsAndTagsFn = @convention(c) (
        CGSConnectionID, UInt32, CFArray, UInt32,
        UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>
    ) -> Unmanaged<CFArray>?
    typealias WindowQueryWindowsFn = @convention(c) (CGSConnectionID, CFArray, Int32) -> Unmanaged<CFTypeRef>?
    typealias WindowQueryResultCopyWindowsFn = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias WindowIteratorAdvanceFn = @convention(c) (CFTypeRef) -> Bool
    typealias WindowIteratorGetUInt32Fn = @convention(c) (CFTypeRef) -> UInt32
    typealias WindowIteratorGetInt32Fn = @convention(c) (CFTypeRef) -> Int32
    typealias WindowIteratorGetUInt64Fn = @convention(c) (CFTypeRef) -> UInt64
    typealias GetProcessForPIDFn = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus
    typealias SetFrontProcessWithOptionsFn = @convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> CGError
    typealias PostEventRecordToFn = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> CGError
    typealias AXUIElementGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    typealias AXUIElementCreateWithRemoteTokenFn = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    typealias WindowListCreateImageFn = @convention(c) (CGRect, UInt32, CGWindowID, UInt32) -> Unmanaged<CGImage>?

    // MARK: Resolution

    private static let skyLight: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT

    private static func resolve<T>(_ name: String, _ type: T.Type) -> T? {
        let pointer = skyLight.flatMap { dlsym($0, name) } ?? dlsym(defaultHandle, name)
        guard let pointer else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    static let mainConnectionID = resolve("CGSMainConnectionID", MainConnectionIDFn.self)
    static let isScreenWatcherPresent = resolve("SLSIsScreenWatcherPresent", IsScreenWatcherPresentFn.self)
    static let getActiveSpace = resolve("CGSGetActiveSpace", GetActiveSpaceFn.self)
    static let copyManagedDisplaySpaces = resolve("CGSCopyManagedDisplaySpaces", CopyManagedDisplaySpacesFn.self)
    static let copyWindowsWithOptionsAndTags = resolve(
        "CGSCopyWindowsWithOptionsAndTags", CopyWindowsWithOptionsAndTagsFn.self)
    static let windowQueryWindows = resolve("SLSWindowQueryWindows", WindowQueryWindowsFn.self)
    static let windowQueryResultCopyWindows = resolve(
        "SLSWindowQueryResultCopyWindows", WindowQueryResultCopyWindowsFn.self)
    static let windowIteratorAdvance = resolve("SLSWindowIteratorAdvance", WindowIteratorAdvanceFn.self)
    static let windowIteratorGetWindowID = resolve("SLSWindowIteratorGetWindowID", WindowIteratorGetUInt32Fn.self)
    static let windowIteratorGetPID = resolve("SLSWindowIteratorGetPID", WindowIteratorGetInt32Fn.self)
    static let windowIteratorGetLevel = resolve("SLSWindowIteratorGetLevel", WindowIteratorGetInt32Fn.self)
    static let windowIteratorGetParentID = resolve("SLSWindowIteratorGetParentID", WindowIteratorGetUInt32Fn.self)
    static let windowIteratorGetTags = resolve("SLSWindowIteratorGetTags", WindowIteratorGetUInt64Fn.self)
    static let windowIteratorGetAttributes = resolve(
        "SLSWindowIteratorGetAttributes", WindowIteratorGetUInt64Fn.self)
    static let getProcessForPID = resolve("GetProcessForPID", GetProcessForPIDFn.self)
    static let setFrontProcessWithOptions = resolve(
        "_SLPSSetFrontProcessWithOptions", SetFrontProcessWithOptionsFn.self)
    static let postEventRecordTo = resolve("SLPSPostEventRecordTo", PostEventRecordToFn.self)
    static let axUIElementGetWindow = resolve("_AXUIElementGetWindow", AXUIElementGetWindowFn.self)
    static let axUIElementCreateWithRemoteToken = resolve(
        "_AXUIElementCreateWithRemoteToken", AXUIElementCreateWithRemoteTokenFn.self)
    static let windowListCreateImage = resolve("CGWindowListCreateImage", WindowListCreateImageFn.self)

    /// Names of the private symbols that could not be resolved (empty when all are present).
    public static var missingSymbols: [String] {
        let table: [(String, Bool)] = [
            ("CGSMainConnectionID", mainConnectionID != nil),
            ("SLSIsScreenWatcherPresent", isScreenWatcherPresent != nil),
            ("CGSGetActiveSpace", getActiveSpace != nil),
            ("CGSCopyManagedDisplaySpaces", copyManagedDisplaySpaces != nil),
            ("CGSCopyWindowsWithOptionsAndTags", copyWindowsWithOptionsAndTags != nil),
            ("SLSWindowQueryWindows", windowQueryWindows != nil),
            ("SLSWindowQueryResultCopyWindows", windowQueryResultCopyWindows != nil),
            ("SLSWindowIteratorAdvance", windowIteratorAdvance != nil),
            ("SLSWindowIteratorGetWindowID", windowIteratorGetWindowID != nil),
            ("SLSWindowIteratorGetPID", windowIteratorGetPID != nil),
            ("SLSWindowIteratorGetLevel", windowIteratorGetLevel != nil),
            ("SLSWindowIteratorGetParentID", windowIteratorGetParentID != nil),
            ("SLSWindowIteratorGetTags", windowIteratorGetTags != nil),
            ("SLSWindowIteratorGetAttributes", windowIteratorGetAttributes != nil),
            ("GetProcessForPID", getProcessForPID != nil),
            ("_SLPSSetFrontProcessWithOptions", setFrontProcessWithOptions != nil),
            ("SLPSPostEventRecordTo", postEventRecordTo != nil),
            ("_AXUIElementGetWindow", axUIElementGetWindow != nil),
            ("_AXUIElementCreateWithRemoteToken", axUIElementCreateWithRemoteToken != nil),
            ("CGWindowListCreateImage", windowListCreateImage != nil),
        ]
        return table.filter { !$0.1 }.map(\.0)
    }

    // MARK: Safe wrappers — Spaces

    /// The main window-server connection, or nil when the symbol is missing.
    static let connection: CGSConnectionID? = mainConnectionID.map { $0() }

    /// `CGSGetActiveSpace`: the active Space id, or nil when unavailable (0 is treated as nil).
    static func activeSpaceID() -> SpaceID? {
        guard let cid = connection, let fn = getActiveSpace else { return nil }
        let id = fn(cid)
        return id == 0 ? nil : id
    }

    /// `CGSCopyManagedDisplaySpaces`, one dictionary per display, raw. Keys seen on macOS 26:
    /// display: "Display Identifier", "Current Space" (dict with "id64"), "Spaces" (array);
    /// Space: "id64" (NSNumber), "type" (0 user, 4 full screen), "uuid", "ManagedSpaceID",
    /// and on full-screen Spaces "pid" (owner) and "fs_wid" (the real window id).
    /// Empty array when unavailable.
    static func managedDisplaySpaces() -> [[String: Any]] {
        guard let cid = connection, let fn = copyManagedDisplaySpaces,
              let array = fn(cid)?.takeRetainedValue()
        else { return [] }
        return array as? [[String: Any]] ?? []
    }

    // MARK: Safe wrappers — windows

    /// `CGSCopyWindowsWithOptionsAndTags(cid, 0, [space], options, …)`: window ids of one Space,
    /// front-to-back. Unfiltered (includes non-app windows); pass the ids to `queryWindows`.
    static func windowIDs(inSpace space: SpaceID, options: UInt32) -> [WindowID] {
        guard let cid = connection, let fn = copyWindowsWithOptionsAndTags else { return [] }
        var setTags: UInt64 = 0
        var clearTags: UInt64 = 0
        guard let array = fn(cid, 0, [NSNumber(value: space)] as CFArray, options, &setTags, &clearTags)?
            .takeRetainedValue() as? [NSNumber]
        else { return [] }
        return array.map(\.uint32Value)
    }

    /// `SLSWindowQueryWindows` + iterator: server-side attributes of the given windows, keyed by id.
    /// Windows that no longer exist are absent. Empty when a symbol is missing.
    static func queryWindows(_ ids: [WindowID]) -> [WindowID: WindowServerRow] {
        guard !ids.isEmpty, let cid = connection,
              let query = windowQueryWindows, let copyWindows = windowQueryResultCopyWindows,
              let advance = windowIteratorAdvance, let getID = windowIteratorGetWindowID,
              let getPID = windowIteratorGetPID, let getLevel = windowIteratorGetLevel,
              let getParent = windowIteratorGetParentID, let getTags = windowIteratorGetTags,
              let getAttributes = windowIteratorGetAttributes
        else { return [:] }
        let numbers = ids.map { NSNumber(value: $0) } as CFArray
        guard let result = query(cid, numbers, Int32(ids.count))?.takeRetainedValue(),
              let iterator = copyWindows(result)?.takeRetainedValue()
        else { return [:] }
        var rows: [WindowID: WindowServerRow] = [:]
        while advance(iterator) {
            let row = WindowServerRow(
                windowID: getID(iterator), pid: getPID(iterator), level: getLevel(iterator),
                parentID: getParent(iterator), tags: getTags(iterator),
                attributes: getAttributes(iterator))
            rows[row.windowID] = row
        }
        return rows
    }

    // MARK: Safe wrappers — activation

    /// `GetProcessForPID`: the process serial number of a pid, or nil.
    static func processSerialNumber(for pid: pid_t) -> ProcessSerialNumberValue? {
        guard let fn = getProcessForPID else { return nil }
        var psn = ProcessSerialNumberValue()
        let status = withUnsafeMutableBytes(of: &psn) { fn(pid, $0.baseAddress!) }
        return status == noErr ? psn : nil
    }

    /// `_SLPSSetFrontProcessWithOptions(psn, windowID, mode)`. Brings the process (and that
    /// window's Space/stage) to the front. Returns false when the symbol is missing or it fails.
    @discardableResult
    static func setFrontProcess(
        _ psn: ProcessSerialNumberValue, windowID: WindowID,
        mode: UInt32 = PrivateAPI.frontProcessUserGenerated
    ) -> Bool {
        guard let fn = setFrontProcessWithOptions else { return false }
        var copy = psn
        let error = withUnsafeMutableBytes(of: &copy) { fn($0.baseAddress!, windowID, mode) }
        return error == .success
    }

    /// Posts the synthetic make-key event pair (`SLPSPostEventRecordTo`, 0xf8-byte record,
    /// byte 0x08 = 0x01 then 0x02) that makes `windowID` the key window of its process.
    /// Returns false when the symbol is missing or either post fails.
    @discardableResult
    static func postMakeKeyEvents(_ psn: ProcessSerialNumberValue, windowID: WindowID) -> Bool {
        guard let fn = postEventRecordTo else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: windowID.littleEndian) { raw in
            for (offset, byte) in raw.enumerated() { bytes[0x3c + offset] = byte }
        }
        for index in 0x20..<0x30 { bytes[index] = 0xff }
        var copy = psn
        return withUnsafeMutableBytes(of: &copy) { psnPointer -> Bool in
            bytes[0x08] = 0x01
            let first = bytes.withUnsafeMutableBufferPointer { fn(psnPointer.baseAddress!, $0.baseAddress!) }
            bytes[0x08] = 0x02
            let second = bytes.withUnsafeMutableBufferPointer { fn(psnPointer.baseAddress!, $0.baseAddress!) }
            return first == .success && second == .success
        }
    }

    // MARK: Safe wrappers — accessibility

    /// `_AXUIElementCreateWithRemoteToken`: an AX element addressed by the app's internal element
    /// id. The token is 20 bytes: pid (Int32), 0 (Int32), the tag 0x636f636f (Int32), element id
    /// (UInt64). This reaches windows on other Spaces, which `kAXWindows` does not list.
    static func axElement(pid: pid_t, elementID: UInt64) -> AXUIElement? {
        guard let fn = axUIElementCreateWithRemoteToken else { return nil }
        var token = Data(capacity: 20)
        withUnsafeBytes(of: Int32(pid)) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0)) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: Int32(0x636f_636f)) { token.append(contentsOf: $0) }
        withUnsafeBytes(of: elementID) { token.append(contentsOf: $0) }
        return fn(token as CFData)?.takeRetainedValue()
    }

    /// `SLSIsScreenWatcherPresent`: whether a process records or shares the screen (a display or
    /// a window, as a stream; a screenshot does not count). Nil when the symbol is missing.
    public static func isScreenWatched() -> Bool? {
        isScreenWatcherPresent.map { $0() }
    }

    /// `CGWindowListCreateImage` of one window alone, without its shadow, at the display's
    /// resolution (list option `.optionIncludingWindow`, image options `.boundsIgnoreFraming`
    /// and `.bestResolution`). Needs the Screen Recording permission. Nil when the symbol is
    /// missing or the window server has no image; a window it does not draw (an overflow
    /// stage, spike S18) comes back fully transparent. Safe to call off the main thread.
    static func windowImage(_ id: WindowID) -> CGImage? {
        windowListCreateImage?(CGRect.null, 1 << 3, id, 1 << 0 | 1 << 3)?.takeRetainedValue()
    }

    /// `_AXUIElementGetWindow`: the CoreGraphics window id of an AX window element, or nil.
    static func windowID(of element: AXUIElement) -> WindowID? {
        guard let fn = axUIElementGetWindow else { return nil }
        var id: CGWindowID = 0
        return fn(element, &id) == .success && id != 0 ? id : nil
    }
}
