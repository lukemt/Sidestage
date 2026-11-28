// Spike app for S1 (panel level), S2 (activation path), S4 (App Exposé),
// S5 (TCC persistence) and S6 (glass in a never-key panel). Throwaway code.
//
// Two panels in the left gap: A = just above the desktop, B = normal level.
// Click a panel's header to cycle the click mode (shared); click an icon to run it.
// Right-click a header to quit. Everything is logged to spikes/out/spike.log.
import AppKit
import ApplicationServices

// MARK: - Logging

let logURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Projects/Sidestage/spikes/out/spike.log")
let stampFormatter: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f
}()
func log(_ s: String) {
    let line = "\(stampFormatter.string(from: Date())) \(s)\n"
    try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.data(using: .utf8)!.write(to: logURL)
    }
}

// MARK: - Private API (all optional; a missing symbol only disables a mode)

let RTLD_DEFAULT_H = UnsafeMutableRawPointer(bitPattern: -2)
func sym<T>(_ name: String, _ type: T.Type) -> T? {
    guard let p = dlsym(RTLD_DEFAULT_H, name) else { log("MISSING SYMBOL \(name)"); return nil }
    return unsafeBitCast(p, to: type)
}
_ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

struct PSN { var hi: UInt32 = 0; var lo: UInt32 = 0 }
typealias CID = Int32

let CGSMainConnectionID = sym("CGSMainConnectionID", (@convention(c) () -> CID).self)!
let CGSGetActiveSpace = sym("CGSGetActiveSpace", (@convention(c) (CID) -> UInt64).self)!
let CGSCopyManagedDisplaySpaces = sym("CGSCopyManagedDisplaySpaces", (@convention(c) (CID) -> Unmanaged<CFArray>).self)!
let CGSCopyWindowsWithOptionsAndTags = sym(
    "CGSCopyWindowsWithOptionsAndTags",
    (@convention(c) (CID, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?).self)!
let SLSWindowQueryWindows = sym("SLSWindowQueryWindows", (@convention(c) (CID, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self)!
let SLSWindowQueryResultCopyWindows = sym("SLSWindowQueryResultCopyWindows", (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self)!
let SLSWindowIteratorAdvance = sym("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self)!
let SLSWindowIteratorGetWindowID = sym("SLSWindowIteratorGetWindowID", (@convention(c) (CFTypeRef) -> UInt32).self)!
let SLSWindowIteratorGetPID = sym("SLSWindowIteratorGetPID", (@convention(c) (CFTypeRef) -> Int32).self)!
let SLSWindowIteratorGetLevel = sym("SLSWindowIteratorGetLevel", (@convention(c) (CFTypeRef) -> Int32).self)!
let SLSWindowIteratorGetParentID = sym("SLSWindowIteratorGetParentID", (@convention(c) (CFTypeRef) -> UInt32).self)!
let SLSWindowIteratorGetTags = sym("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self)!
let SLSWindowIteratorGetAttributes = sym("SLSWindowIteratorGetAttributes", (@convention(c) (CFTypeRef) -> UInt64).self)!

let GetProcessForPID = sym("GetProcessForPID", (@convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus).self)
let SLPSSetFrontProcessWithOptions = sym("_SLPSSetFrontProcessWithOptions", (@convention(c) (UnsafeMutableRawPointer, UInt32, UInt32) -> CGError).self)
let SLPSPostEventRecordTo = sym("SLPSPostEventRecordTo", (@convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> CGError).self)
let AXUIElementGetWindow = sym("_AXUIElementGetWindow", (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self)
let CoreDockSendNotification = sym("CoreDockSendNotification", (@convention(c) (CFString, Int32) -> Void).self)

let cid = CGSMainConnectionID()

// MARK: - Inventory (filter established by spike S3)

struct AppInfo {
    let app: NSRunningApplication
    var currentSpaceWindows: [UInt32]   // front-to-back
    var totalWindows: Int               // across all Spaces
}

func spaceWindows(_ space: UInt64) -> [(wid: UInt32, pid: Int32)] {
    var set: UInt64 = 0, clear: UInt64 = 0
    guard let arr = CGSCopyWindowsWithOptionsAndTags(cid, 0, [NSNumber(value: space)] as CFArray, 0x2, &set, &clear)?
        .takeRetainedValue() as? [NSNumber], !arr.isEmpty,
        let q = SLSWindowQueryWindows(cid, arr as CFArray, Int32(arr.count))?.takeRetainedValue(),
        let it = SLSWindowQueryResultCopyWindows(q)?.takeRetainedValue() else { return [] }
    var rows: [UInt32: Int32] = [:]
    while SLSWindowIteratorAdvance(it) {
        let tags = SLSWindowIteratorGetTags(it), attrs = SLSWindowIteratorGetAttributes(it)
        guard SLSWindowIteratorGetParentID(it) == 0, SLSWindowIteratorGetLevel(it) == 0 else { continue }
        let a = (attrs & 0x2) != 0 || (tags & 0x0400_0000_0000_0000) != 0
        let b = (tags & 0x1) != 0 || ((tags & 0x2) != 0 && (tags & 0x8000_0000) != 0)
        if a && b { rows[SLSWindowIteratorGetWindowID(it)] = SLSWindowIteratorGetPID(it) }
    }
    return arr.compactMap { n in rows[n.uint32Value].map { (n.uint32Value, $0) } }
}

func allSpaceIDs() -> [UInt64] {
    let displays = CGSCopyManagedDisplaySpaces(cid).takeRetainedValue() as? [[String: Any]] ?? []
    return displays.flatMap { ($0["Spaces"] as? [[String: Any]] ?? []).compactMap { ($0["id64"] as? NSNumber)?.uint64Value } }
}

func inventory() -> [AppInfo] {
    let me = ProcessInfo.processInfo.processIdentifier
    let running = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications
        .filter { $0.activationPolicy == .regular && $0.processIdentifier != me }
        .map { ($0.processIdentifier, $0) })
    let active = CGSGetActiveSpace(cid)
    var current: [Int32: [UInt32]] = [:]
    var total: [Int32: Set<UInt32>] = [:]
    for space in allSpaceIDs() {
        for w in spaceWindows(space) where running[w.pid] != nil {
            total[w.pid, default: []].insert(w.wid)
            if space == active { current[w.pid, default: []].append(w.wid) }
        }
    }
    return current.map { AppInfo(app: running[$0.key]!, currentSpaceWindows: $0.value, totalWindows: total[$0.key]?.count ?? 0) }
        .sorted { ($0.app.localizedName ?? "") < ($1.app.localizedName ?? "") }
}

// MARK: - AX helpers

func axValue(_ e: AXUIElement, _ attr: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
}
func axChildren(_ e: AXUIElement) -> [AXUIElement] { axValue(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

func axWindow(pid: pid_t, wid: UInt32) -> AXUIElement? {
    guard let get = AXUIElementGetWindow else { return nil }
    let windows = axValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
    for w in windows {
        var id: CGWindowID = 0
        if get(w, &id) == .success, id == wid { return w }
    }
    return nil
}

func dockItem(for app: NSRunningApplication) -> AXUIElement? {
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
    for list in axChildren(AXUIElementCreateApplication(dock.processIdentifier)) {
        for item in axChildren(list) where (axValue(item, kAXSubroleAttribute) as? String) == "AXApplicationDockItem" {
            if let url = axValue(item, kAXURLAttribute) as? URL, let b = app.bundleURL,
               url.standardizedFileURL.path == b.standardizedFileURL.path { return item }
            if let t = axValue(item, kAXTitleAttribute) as? String, t == app.localizedName { return item }
        }
    }
    return nil
}


// MARK: - S7: Stage Manager membership via WindowManager's AX tree

func dumpWindowManagerAX(reason: String) {
    guard let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first else {
        log("WMAX no WindowManager process"); return
    }
    log("WMAX ---- dump (\(reason)) pid=\(wm.processIdentifier)")
    var count = 0
    func walk(_ e: AXUIElement, depth: Int) {
        guard depth <= 7, count < 400 else { return }
        count += 1
        let role = axValue(e, kAXRoleAttribute) as? String ?? "?"
        let sub = axValue(e, kAXSubroleAttribute) as? String ?? ""
        let title = axValue(e, kAXTitleAttribute) as? String ?? ""
        let desc = axValue(e, kAXDescriptionAttribute) as? String ?? ""
        var frame = ""
        if let p = axValue(e, kAXPositionAttribute), let z = axValue(e, kAXSizeAttribute) {
            var pt = CGPoint.zero, sz = CGSize.zero
            AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(z as! AXValue, .cgSize, &sz)
            frame = "\(Int(pt.x)),\(Int(pt.y)) \(Int(sz.width))x\(Int(sz.height))"
        }
        let wids = axValue(e, "AXWindowsIDs") as? [NSNumber]
        var names: CFArray?
        AXUIElementCopyAttributeNames(e, &names)
        let extra = (names as? [String] ?? []).filter { !["AXRole","AXSubrole","AXTitle","AXDescription","AXPosition","AXSize","AXChildren","AXParent","AXFrame","AXRoleDescription","AXEnabled","AXFocused","AXTopLevelUIElement","AXWindow","AXHelp","AXChildrenInNavigationOrder"].contains($0) }
        log("WMAX \(String(repeating: "  ", count: depth))\(role)\(sub.isEmpty ? "" : "/\(sub)") t='\(title)' d='\(desc)' [\(frame)]\(wids.map { " WIDS=\($0)" } ?? "") attrs=\(extra)")
        for c in axChildren(e) { walk(c, depth: depth + 1) }
    }
    walk(AXUIElementCreateApplication(wm.processIdentifier), depth: 0)
    log("WMAX ---- end, \(count) nodes")
}


// MARK: - S8: full-screen Spaces and window titles without Screen Recording

let SLSWindowIteratorCopyTitle = sym("SLSWindowIteratorCopyTitle", (@convention(c) (CFTypeRef) -> Unmanaged<CFString>?).self)

func dumpTitles() {
    log("S8 screenRecordingGranted=\(CGPreflightScreenCaptureAccess())")
    let displays = CGSCopyManagedDisplaySpaces(cid).takeRetainedValue() as? [[String: Any]] ?? []
    let me = ProcessInfo.processInfo.processIdentifier
    for d in displays {
        for sp in d["Spaces"] as? [[String: Any]] ?? [] {
            let id = (sp["id64"] as? NSNumber)?.uint64Value ?? 0
            let type = (sp["type"] as? NSNumber)?.intValue ?? -1
            log("S8 space \(id) type=\(type) keys=\(sp.keys.sorted()) pid=\(sp["pid"] ?? "-") fs_wid=\(sp["fs_wid"] ?? "-")")
            var set: UInt64 = 0, clear: UInt64 = 0
            guard let arr = CGSCopyWindowsWithOptionsAndTags(cid, 0, [NSNumber(value: id)] as CFArray, 0x7, &set, &clear)?
                .takeRetainedValue() as? [NSNumber], !arr.isEmpty,
                let q = SLSWindowQueryWindows(cid, arr as CFArray, 1)?.takeRetainedValue(),
                let it = SLSWindowQueryResultCopyWindows(q)?.takeRetainedValue() else { continue }
            while SLSWindowIteratorAdvance(it) {
                let pid = SLSWindowIteratorGetPID(it)
                guard SLSWindowIteratorGetParentID(it) == 0, SLSWindowIteratorGetLevel(it) == 0, pid != me,
                      let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
                let wid = SLSWindowIteratorGetWindowID(it)
                let slsTitle = SLSWindowIteratorCopyTitle.flatMap { $0(it)?.takeRetainedValue() as String? }
                let axTitle = axWindow(pid: pid, wid: wid).flatMap { axValue($0, kAXTitleAttribute) as? String }
                log("S8   wid=\(wid) app=\(app.localizedName ?? "?") tags=\(String(SLSWindowIteratorGetTags(it), radix: 16)) attrs=\(String(SLSWindowIteratorGetAttributes(it), radix: 16)) slsTitle=\(slsTitle.map { "'\($0.prefix(30))'" } ?? "nil") axTitle=\(axTitle.map { "'\($0.prefix(30))'" } ?? "nil")")
            }
        }
    }
}

// MARK: - Click modes

enum Mode: Int, CaseIterable {
    case activate, openApp, slps200, slps100, dockPress, axExpose, frontThenExpose
    var short: String {
        switch self {
        case .activate: "a activate"
        case .openApp: "b openApp"
        case .slps200: "c SLPS 200"
        case .slps100: "d SLPS 100"
        case .dockPress: "e DockPress"
        case .axExpose: "f AXExposé"
        case .frontThenExpose: "g front+Exp"
        }
    }
}

func slpsFront(_ info: AppInfo, wid: UInt32, flags: UInt32, makeKeyAndRaise: Bool) -> String {
    guard let getPSN = GetProcessForPID, let front = SLPSSetFrontProcessWithOptions else { return "symbols missing" }
    var psn = PSN()
    let s = getPSN(info.app.processIdentifier, &psn)
    let r = front(&psn, wid, flags)
    var out = "GetProcessForPID=\(s) SLPSSetFront=\(r.rawValue)"
    guard makeKeyAndRaise, wid != 0 else { return out }
    if let post = SLPSPostEventRecordTo {
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8; bytes[0x3a] = 0x10
        withUnsafeBytes(of: wid) { for (i, b) in $0.enumerated() { bytes[0x3c + i] = b } }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01; let r1 = post(&psn, &bytes)
        bytes[0x08] = 0x02; let r2 = post(&psn, &bytes)
        out += " makeKey=\(r1.rawValue),\(r2.rawValue)"
    }
    if let w = axWindow(pid: info.app.processIdentifier, wid: wid) {
        out += " AXRaise=\(AXUIElementPerformAction(w, kAXRaiseAction as CFString).rawValue)"
    } else {
        out += " AXRaise=window-not-found"
    }
    return out
}

func runMode(_ mode: Mode, on info: AppInfo, panel: String) {
    let name = info.app.localizedName ?? "?"
    let wid = info.currentSpaceWindows.first ?? 0
    var result = ""
    switch mode {
    case .activate:
        result = "activate()=\(info.app.activate(options: []))"
    case .openApp:
        if let url = info.app.bundleURL {
            let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
                log("   openApplication completion err=\(String(describing: err))")
            }
            result = "openApplication requested"
        }
    case .slps200:
        result = slpsFront(info, wid: wid, flags: 0x200, makeKeyAndRaise: true)
    case .slps100:
        result = slpsFront(info, wid: 0, flags: 0x100, makeKeyAndRaise: false)
    case .dockPress:
        if let item = dockItem(for: info.app) {
            result = "AXPress=\(AXUIElementPerformAction(item, kAXPressAction as CFString).rawValue)"
        } else { result = "dock item not found" }
    case .axExpose:
        if let item = dockItem(for: info.app) {
            var names: CFArray?
            AXUIElementCopyActionNames(item, &names)
            result = "AXShowExpose=\(AXUIElementPerformAction(item, "AXShowExpose" as CFString).rawValue) actions=\(names as? [String] ?? [])"
        } else { result = "dock item not found" }
    case .frontThenExpose:
        result = slpsFront(info, wid: wid, flags: 0x200, makeKeyAndRaise: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if let send = CoreDockSendNotification {
                send("com.apple.expose.front.awake" as CFString, 0); log("   CoreDockSendNotification sent")
            } else { log("   CoreDockSendNotification missing") }
        }
    }
    log("CLICK panel=\(panel) mode=[\(mode.short)] app=\(name) wid=\(wid) windows(cur/total)=\(info.currentSpaceWindows.count)/\(info.totalWindows) -> \(result)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        let front = NSWorkspace.shared.frontmostApplication
        log("   after 0.6s frontmost=\(front?.localizedName ?? "?") \(front?.processIdentifier == info.app.processIdentifier ? "OK" : "MISMATCH")")
    }
}

// MARK: - Views

final class IconView: NSView {
    var info: AppInfo
    var isFront = false
    var onClick: (AppInfo) -> Void = { _ in }
    init(info: AppInfo, frame: NSRect) { self.info = info; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick(info) }
    override func draw(_ dirtyRect: NSRect) {
        if isFront {
            NSColor.controlAccentColor.withAlphaComponent(0.35).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 10, yRadius: 10).fill()
        }
        info.app.icon?.draw(in: bounds.insetBy(dx: 3, dy: 3))
        if info.totalWindows > 1 {
            let s = "\(info.totalWindows)" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: NSColor.white]
            let r = NSRect(x: bounds.maxX - 15, y: 1, width: 14, height: 14)
            NSColor.systemRed.setFill(); NSBezierPath(ovalIn: r).fill()
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2), withAttributes: attrs)
        }
    }
}

final class HeaderView: NSView {
    var title = ""; var subtitle = "" { didSet { needsDisplay = true } }
    var onClick: () -> Void = {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick() }
    override func rightMouseDown(with event: NSEvent) { log("QUIT via header right-click"); NSApp.terminate(nil) }
    override func draw(_ dirtyRect: NSRect) {
        (title as NSString).draw(at: NSPoint(x: 6, y: bounds.height - 22),
            withAttributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.labelColor])
        (subtitle as NSString).draw(at: NSPoint(x: 4, y: 4),
            withAttributes: [.font: NSFont.systemFont(ofSize: 8.5, weight: .medium), .foregroundColor: NSColor.labelColor])
    }
}

final class StripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PanelController {
    let tag: String
    let panel: StripPanel
    let header = HeaderView()
    let container = NSView()
    var icons: [IconView] = []

    init(tag: String, title: String, level: NSWindow.Level, behavior: NSWindow.CollectionBehavior, frame: NSRect) {
        self.tag = tag
        panel = StripPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = level
        panel.collectionBehavior = behavior
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false

        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let veHeight: CGFloat = 40
        // S6: Liquid Glass on top, classic vibrancy slab at the bottom, for comparison.
        let glassFrame = NSRect(x: 0, y: veHeight + 6, width: frame.width, height: frame.height - veHeight - 6)
        container.frame = NSRect(origin: .zero, size: glassFrame.size)
        let glass = NSGlassEffectView(frame: glassFrame)
        glass.cornerRadius = 16
        glass.contentView = container
        root.addSubview(glass)

        let ve = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: frame.width, height: veHeight))
        ve.material = .hudWindow; ve.blendingMode = .behindWindow; ve.state = .active
        ve.wantsLayer = true; ve.layer?.cornerRadius = 12; ve.layer?.masksToBounds = true
        let veLabel = NSTextField(labelWithString: "VE")
        veLabel.frame = NSRect(x: 8, y: 11, width: 40, height: 16)
        ve.addSubview(veLabel)
        root.addSubview(ve)

        header.title = title
        header.frame = NSRect(x: 0, y: container.bounds.height - 44, width: frame.width, height: 40)
        container.addSubview(header)

        panel.contentView = root
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            guard let self else { return }
            log("OCCLUSION panel=\(self.tag) visible=\(self.panel.occlusionState.contains(.visible)) isVisible=\(self.panel.isVisible) onActiveSpace=\(self.panel.isOnActiveSpace)")
        }
    }

    func update(apps: [AppInfo], frontPid: pid_t?, onClick: @escaping (AppInfo) -> Void) {
        icons.forEach { $0.removeFromSuperview() }
        icons = []
        let size: CGFloat = 44
        var y = header.frame.minY - size - 2
        for info in apps where y >= 0 {
            let v = IconView(info: info, frame: NSRect(x: (container.bounds.width - size) / 2, y: y, width: size, height: size))
            v.isFront = info.app.processIdentifier == frontPid
            v.onClick = onClick
            container.addSubview(v)
            icons.append(v)
            y -= size + 2
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panels: [PanelController] = []
    var mode: Mode = .slps200
    var lastSignature = ""

    func applicationDidFinishLaunching(_ note: Notification) {
        let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        log("==== LAUNCH pid=\(ProcessInfo.processInfo.processIdentifier) AXTrusted=\(trusted) activeSpace=\(CGSGetActiveSpace(cid))")

        guard let screen = NSScreen.main else { return }
        let vf = screen.visibleFrame
        let width: CGFloat = 60, gap: CGFloat = 8
        let h = (vf.height - gap * 3) / 2
        let x = screen.frame.minX + 6
        let desktopPlusOne = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

        panels = [
            PanelController(tag: "A", title: "A desk", level: desktopPlusOne,
                            behavior: [.canJoinAllSpaces, .stationary, .ignoresCycle],
                            frame: NSRect(x: x, y: vf.minY + gap * 2 + h, width: width, height: h)),
            PanelController(tag: "B", title: "B norm", level: .normal,
                            behavior: [.canJoinAllApplications, .canJoinAllSpaces, .stationary, .ignoresCycle],
                            frame: NSRect(x: x, y: vf.minY + gap, width: width, height: h)),
        ]
        for p in panels {
            p.header.onClick = { [weak self] in self?.cycleMode() }
            log("PANEL \(p.tag) level=\(p.panel.level.rawValue) frame=\(p.panel.frame) windowNumber=\(p.panel.windowNumber)")
        }
        refresh(force: true)
        dumpWindowManagerAX(reason: "launch")
        dumpTitles()

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            log("EVENT didActivate \(app?.localizedName ?? "?")")
            self?.refresh(force: true)
        }
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            log("EVENT activeSpaceDidChange -> \(CGSGetActiveSpace(cid))")
            self?.refresh(force: true)
        }
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh(force: false) }
    }

    func cycleMode() {
        mode = Mode(rawValue: (mode.rawValue + 1) % Mode.allCases.count)!
        log("MODE -> [\(mode.short)]")
        dumpWindowManagerAX(reason: "mode cycle")
        refresh(force: true)
    }

    func refresh(force: Bool) {
        let apps = inventory()
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let signature = apps.map { "\($0.app.processIdentifier):\($0.currentSpaceWindows.count):\($0.totalWindows)" }.joined(separator: ",")
            + "|\(front ?? 0)|\(mode.rawValue)|\(AXIsProcessTrusted())"
        guard force || signature != lastSignature else { return }
        if signature != lastSignature {
            log("STRIP ax=\(AXIsProcessTrusted()) apps=[\(apps.map { "\($0.app.localizedName ?? "?")(\($0.currentSpaceWindows.count)/\($0.totalWindows))" }.joined(separator: ", "))]")
        }
        lastSignature = signature
        for p in panels {
            p.header.subtitle = mode.short
            p.update(apps: apps, frontPid: front) { [weak self] info in
                guard let self else { return }
                runMode(self.mode, on: info, panel: p.tag)
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
// rebuild marker
