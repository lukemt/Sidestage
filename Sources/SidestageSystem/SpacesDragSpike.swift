// Spike S14/S15 harness (DESIGN.md "Spike outcomes"): with SIP on, can another app's window be
// moved to another Space, and can Spaces be reordered — by simulating what a user does?
// Self-contained on purpose (own dlsym, no SidestageCore) so `spikes/s14-spaces-drag` builds it
// standalone too. Run it inside the running Sidestage, which has the Accessibility grant (an
// instance started with `open -n` read as untrusted on 26.7.1), over the local API:
//
//   curl -s -X POST -H "Authorization: Bearer $(cat ~/Library/Application\ Support/Sidestage/api-token)" \
//        --data '["info"]' http://127.0.0.1:47600/v1/debug/spike-spaces
//
//   info                              Spaces in order, windows per Space, the Ctrl+N and
//                                     "rearrange Spaces" settings, the Accessibility grant
//   titlebar <wid> <n|left|right|+k|-k> [dx dy]
//                                     route A: hold the window's title bar (dx/dy from its
//                                     top-left, default: middle, 6 pt down), press "Switch to
//                                     Desktop n" (or Ctrl+←/→ k times), release
//   mc-dump [--stay]                  open Mission Control, dump the Dock's AX tree
//   mc-window <title part> <n>        route B: in Mission Control drag the window thumbnail
//                                     whose AX title contains <title part> onto desktop n
//   mc-space <from> <to>              S15: in Mission Control drag desktop button <from> onto
//                                     the place of desktop <to>
//   skylight <wid> <space id>         recheck of S9 plus CGSAddWindowsToSpaces/Remove
//
// Not part of the app's rules; fold what proves out into PrivateAPI.swift and remove this.
import AppKit
import ApplicationServices
import CoreGraphics

public enum SpacesDragSpike {
    /// Where every output line goes.
    nonisolated(unsafe) static var say: (String) -> Void = { print($0) }

    // MARK: Private symbols

    static let H = UnsafeMutableRawPointer(bitPattern: -2)
    static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    static func sym<T>(_ n: String, _ t: T.Type) -> T? { _ = skyLight; return dlsym(H, n).map { unsafeBitCast($0, to: t) } }

    typealias CID = Int32
    static let mainConn = sym("CGSMainConnectionID", (@convention(c) () -> CID).self)!
    static let activeSpace = sym("CGSGetActiveSpace", (@convention(c) (CID) -> UInt64).self)!
    static let managedSpaces = sym("CGSCopyManagedDisplaySpaces", (@convention(c) (CID) -> Unmanaged<CFArray>?).self)!
    static let spacesFor = sym("CGSCopySpacesForWindows", (@convention(c) (CID, Int32, CFArray) -> Unmanaged<CFArray>?).self)!
    static let windowsInSpaces = sym(
        "CGSCopyWindowsWithOptionsAndTags",
        (@convention(c) (CID, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>)
            -> Unmanaged<CFArray>?).self)!
    static let moveDirect = sym("SLSMoveWindowsToManagedSpace", (@convention(c) (CID, CFArray, UInt64) -> Void).self)
    static let addToSpaces = sym("CGSAddWindowsToSpaces", (@convention(c) (CID, CFArray, CFArray) -> Void).self)
    static let removeFromSpaces = sym("CGSRemoveWindowsFromSpaces", (@convention(c) (CID, CFArray, CFArray) -> Void).self)
    static let axGetWindow = sym("_AXUIElementGetWindow", (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self)

    static let cid = mainConn()

    // MARK: Spaces and windows

    struct Space { var id: UInt64; var type: Int; var display: String; var userIndex: Int? }

    static func spaces() -> [Space] {
        var out: [Space] = []
        var n = 0
        let displays = managedSpaces(cid)?.takeRetainedValue() as? [[String: Any]] ?? []
        for d in displays {
            let display = d["Display Identifier"] as? String ?? "?"
            for s in d["Spaces"] as? [[String: Any]] ?? [] {
                let id = (s["id64"] as? NSNumber)?.uint64Value ?? 0
                let type = (s["type"] as? NSNumber)?.intValue ?? -1
                var index: Int?
                if type == 0 { n += 1; index = n }
                out.append(Space(id: id, type: type, display: display, userIndex: index))
            }
        }
        return out
    }

    static func spacesOf(_ wid: UInt32) -> [UInt64] {
        (spacesFor(cid, 7, [NSNumber(value: wid)] as CFArray)?.takeRetainedValue() as? [NSNumber])?.map(\.uint64Value) ?? []
    }

    static func windowIDs(space: UInt64) -> [UInt32] {
        var set: UInt64 = 0, clear: UInt64 = 0
        return (windowsInSpaces(cid, 0, [NSNumber(value: space)] as CFArray, 0x2, &set, &clear)?
            .takeRetainedValue() as? [NSNumber])?.map(\.uint32Value) ?? []
    }

    struct CGWin { var wid: UInt32; var pid: Int32; var owner: String; var title: String; var bounds: CGRect; var layer: Int }

    /// Every window the window server lists (all Spaces), keyed by id. Titles need Screen Recording.
    static func cgWindows() -> [UInt32: CGWin] {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var out: [UInt32: CGWin] = [:]
        for w in list {
            guard let wid = (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            var rect = CGRect.zero
            if let b = w[kCGWindowBounds as String] as? NSDictionary { CGRectMakeWithDictionaryRepresentation(b, &rect) }
            out[wid] = CGWin(
                wid: wid, pid: (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0,
                owner: w[kCGWindowOwnerName as String] as? String ?? "?",
                title: w[kCGWindowName as String] as? String ?? "",
                bounds: rect, layer: (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1)
        }
        return out
    }

    // MARK: Settings that decide whether the routes can work

    struct HotKey { var enabled: Bool; var keyCode: CGKeyCode; var flags: CGEventFlags }

    /// `com.apple.symbolichotkeys`: 118… = Switch to Desktop 1…, 79 = Move left a space,
    /// 81 = Move right a space. parameters = [character, key code, modifier mask].
    static func hotKey(_ id: Int) -> HotKey? {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
                .dictionary(forKey: "AppleSymbolicHotKeys"),
              let entry = all[String(id)] as? [String: Any]
        else { return nil }
        let enabled = (entry["enabled"] as? NSNumber)?.boolValue ?? false
        let params = ((entry["value"] as? [String: Any])?["parameters"] as? [NSNumber])?.map(\.intValue) ?? []
        guard params.count == 3 else {
            // No stored key: the system default. Only the arrow entries have one that is usable.
            switch id {
            case 79: return HotKey(enabled: enabled, keyCode: 123, flags: [.maskControl, .maskSecondaryFn])
            case 81: return HotKey(enabled: enabled, keyCode: 124, flags: [.maskControl, .maskSecondaryFn])
            default: return HotKey(enabled: enabled, keyCode: 0, flags: [])
            }
        }
        var flags: CGEventFlags = []
        let mask = params[2]
        if mask & 0x20000 != 0 { flags.insert(.maskShift) }
        if mask & 0x40000 != 0 { flags.insert(.maskControl) }
        if mask & 0x80000 != 0 { flags.insert(.maskAlternate) }
        if mask & 0x100000 != 0 { flags.insert(.maskCommand) }
        if mask & 0x800000 != 0 { flags.insert(.maskSecondaryFn) }
        return HotKey(enabled: enabled, keyCode: CGKeyCode(params[1]), flags: flags)
    }

    /// The shortcut and how often to press it: "n" = Switch to Desktop n once, "+k"/"-k" = k steps
    /// right/left, "left"/"right" = one step.
    static func desktopHotKey(_ target: String) -> (HotKey, Int)? {
        if let k = Int(target), target.hasPrefix("+") || target.hasPrefix("-") {
            return hotKey(k > 0 ? 81 : 79).map { ($0, abs(k)) }
        }
        switch target {
        case "left": return hotKey(79).map { ($0, 1) }
        case "right": return hotKey(81).map { ($0, 1) }
        default:
            guard let n = Int(target), (1...16).contains(n) else { return nil }
            return hotKey(117 + n).map { ($0, 1) }
        }
    }

    // MARK: Events

    static var source = CGEventSource(stateID: .hidSystemState)
    static var tap: CGEventTapLocation = .cghidEventTap

    static func post(_ type: CGEventType, _ p: CGPoint, flags: CGEventFlags = []) {
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
        e?.flags = flags
        e?.post(tap: tap)
    }

    /// The modifier keys go down first and up last, as with a real keyboard: the Space-switch
    /// shortcuts are matched on the modifier state, not only on the key event's flags.
    static func key(_ hk: HotKey) {
        let modifiers: [(CGEventFlags, CGKeyCode)] = [
            (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55),
        ].filter { hk.flags.contains($0.0) }
        var held: CGEventFlags = []
        for (flag, code) in modifiers {
            held.insert(flag)
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
            e?.flags = held
            e?.post(tap: tap)
            usleep(20_000)
        }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: hk.keyCode, keyDown: down)
            e?.flags = hk.flags
            e?.post(tap: tap)
            usleep(30_000)
        }
        for (flag, code) in modifiers.reversed() {
            held.remove(flag)
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
            e?.flags = held
            e?.post(tap: tap)
            usleep(20_000)
        }
    }

    /// Only the shortcut, no window: does a synthetic press switch Spaces at all?
    /// `key <target> [hid|session|annotated] [hid|combined|private|none] [flags hex]`
    static func keyOnly(_ args: [String]) {
        guard let target = args.first, var (hk, presses) = desktopHotKey(target) else {
            say("usage: key <n|left|right|+k|-k> [tap] [source] [flags]"); return
        }
        if args.count > 1 {
            tap = ["session": .cgSessionEventTap, "annotated": .cgAnnotatedSessionEventTap][args[1]] ?? .cghidEventTap
        }
        if args.count > 2 {
            switch args[2] {
            case "combined": source = CGEventSource(stateID: .combinedSessionState)
            case "private": source = CGEventSource(stateID: .privateState)
            case "none": source = nil
            default: source = CGEventSource(stateID: .hidSystemState)
            }
        }
        if args.count > 3, let raw = UInt64(args[3], radix: 16) { hk.flags = CGEventFlags(rawValue: raw) }
        say("tap=\(tap.rawValue) source=\(args.count > 2 ? args[2] : "hid") flags=0x\(String(hk.flags.rawValue, radix: 16))")
        say("before: current=\(activeSpace(cid))")
        for _ in 0..<presses { key(hk); usleep(900_000) }
        say("after: current=\(activeSpace(cid))")
    }

    static func escape() { key(HotKey(enabled: true, keyCode: 53, flags: [])) }

    /// A visible, stepwise drag; the Dock ignores a drag that jumps.
    static func drag(from a: CGPoint, to b: CGPoint, steps: Int = 25) {
        post(.mouseMoved, a); usleep(150_000)
        post(.leftMouseDown, a); usleep(250_000)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            usleep(20_000)
        }
        usleep(400_000)
        post(.leftMouseUp, b)
    }

    static func currentCursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    // MARK: AX

    static func ax(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    static func axString(_ e: AXUIElement, _ a: String) -> String? { ax(e, a) as? String }
    static func axChildren(_ e: AXUIElement) -> [AXUIElement] { ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    static func axFrame(_ e: AXUIElement) -> CGRect? {
        guard let p = ax(e, kAXPositionAttribute), let s = ax(e, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    struct Node { var element: AXUIElement; var depth: Int; var role: String; var subrole: String; var title: String; var frame: CGRect? }

    static func walk(_ e: AXUIElement, depth: Int = 0, maxDepth: Int = 10, into out: inout [Node]) {
        let title = [axString(e, kAXTitleAttribute), axString(e, kAXDescriptionAttribute),
                     axString(e, kAXIdentifierAttribute)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
        out.append(Node(element: e, depth: depth, role: axString(e, kAXRoleAttribute) ?? "?",
                        subrole: axString(e, kAXSubroleAttribute) ?? "", title: title, frame: axFrame(e)))
        guard depth < maxDepth else { return }
        for c in axChildren(e) { walk(c, depth: depth + 1, maxDepth: maxDepth, into: &out) }
    }

    static func dockNodes() -> [Node] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [] }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1.0)
        var out: [Node] = []
        walk(app, into: &out)
        return out
    }

    static func printNodes(_ nodes: [Node]) {
        for n in nodes {
            let f = n.frame.map { String(format: "(%.0f,%.0f %.0fx%.0f)", $0.minX, $0.minY, $0.width, $0.height) } ?? ""
            say(String(repeating: "  ", count: n.depth) + "\(n.role) \(n.subrole) \"\(n.title)\" \(f)")
        }
    }

    static func toggleMissionControl() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
    }

    static func openMissionControl() -> [Node] {
        toggleMissionControl()
        usleep(1_200_000)
        // Hover the Spaces bar so it expands from labels to thumbnails, then read the frames.
        post(.mouseMoved, CGPoint(x: (NSScreen.main?.frame.midX ?? 800), y: 8))
        usleep(800_000)
        return dockNodes()
    }

    static func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }

    /// The window thumbnails of Mission Control: the buttons inside the group "mc.windows" (the
    /// Dock's own items have the same titles, e.g. the Downloads stack).
    static func missionControlWindows(_ nodes: [Node]) -> [Node] {
        guard let start = nodes.firstIndex(where: { $0.title.contains("mc.windows") }) else { return [] }
        let depth = nodes[start].depth
        return nodes[(start + 1)...].prefix { $0.depth > depth }
            .filter { $0.role == "AXButton" && $0.frame != nil }
    }

    /// Desktop buttons of the Spaces bar: AX titles seen in other tools are "Desktop n".
    static func desktopButton(_ nodes: [Node], _ n: Int) -> Node? {
        nodes.first { $0.frame != nil && ($0.title == "Desktop \(n)" || $0.title.hasPrefix("Desktop \(n) |")) }
    }

    // MARK: Commands

    static func info() {
        say("accessibility trusted: \(AXIsProcessTrusted()) post-event access: \(CGPreflightPostEventAccess()) listen-event access: \(CGPreflightListenEventAccess())")
        let active = activeSpace(cid)
        let wins = cgWindows()
        for s in spaces() {
            let label = s.userIndex.map { "Desktop \($0)" } ?? (s.type == 4 ? "full screen" : "type \(s.type)")
            say("\nspace \(s.id) \(label)\(s.id == active ? "  (current)" : "") display=\(s.display)")
            for wid in windowIDs(space: s.id) {
                guard let w = wins[wid], w.layer == 0, w.bounds.width >= 100 else { continue }
                say("  wid \(wid) pid \(w.pid) \(w.owner) \"\(w.title)\" \(Int(w.bounds.minX)),\(Int(w.bounds.minY)) \(Int(w.bounds.width))x\(Int(w.bounds.height))")
            }
        }
        say("\nSwitch to Desktop n shortcuts:")
        for n in 1...9 {
            let hk = hotKey(117 + n)
            say("  \(n): \(hk.map { "enabled=\($0.enabled) key=\($0.keyCode) flags=0x\(String($0.flags.rawValue, radix: 16))" } ?? "not set")")
        }
        for (name, id) in [("left", 79), ("right", 81)] {
            let hk = hotKey(id)
            say("  \(name): \(hk.map { "enabled=\($0.enabled) key=\($0.keyCode)" } ?? "not set")")
        }
        let mru = UserDefaults(suiteName: "com.apple.dock")?.object(forKey: "mru-spaces")
        say("\nAutomatically rearrange Spaces (com.apple.dock mru-spaces): \(mru.map { "\($0)" } ?? "unset = on")")
    }

    static func titlebar(_ args: [String]) {
        guard args.count >= 2, let wid = UInt32(args[0]), let (hk, presses) = desktopHotKey(args[1]) else {
            say("usage: titlebar <wid> <n|left|right|+k|-k> [dx dy]  (or the shortcut is not set)"); return
        }
        say("shortcut enabled=\(hk.enabled) key=\(hk.keyCode) flags=0x\(String(hk.flags.rawValue, radix: 16))")
        guard let w = cgWindows()[wid] else { say("no such window"); return }
        let before = spacesOf(wid)
        say("before: \(before) current=\(activeSpace(cid))")
        if !before.contains(activeSpace(cid)) { say("note: window is not on the current Space") }
        // Front the app so its window is not covered (Stage Manager: brings its stage in).
        NSRunningApplication(processIdentifier: w.pid)?.activate()
        usleep(700_000)
        guard let fresh = cgWindows()[wid] else { say("window gone"); return }
        let dx = args.count >= 4 ? CGFloat(Double(args[2]) ?? 0) : fresh.bounds.width / 2
        let dy = args.count >= 4 ? CGFloat(Double(args[3]) ?? 6) : 6
        let grab = CGPoint(x: fresh.bounds.minX + dx, y: fresh.bounds.minY + dy)
        say("grab at \(grab) in \(fresh.bounds)")
        let cursor = currentCursor()
        let t0 = Date()
        post(.mouseMoved, grab); usleep(100_000)
        post(.leftMouseDown, grab); usleep(200_000)
        post(.leftMouseDragged, CGPoint(x: grab.x + 2, y: grab.y)); usleep(100_000)
        post(.leftMouseDragged, CGPoint(x: grab.x + 1, y: grab.y)); usleep(150_000)
        for _ in 0..<presses { key(hk); usleep(900_000) }
        post(.leftMouseUp, CGPoint(x: grab.x + 1, y: grab.y))
        usleep(400_000)
        post(.mouseMoved, cursor)
        say("after: \(spacesOf(wid)) current=\(activeSpace(cid)) (\(String(format: "%.2f", Date().timeIntervalSince(t0))) s)")
    }

    /// What lies along a window's top strip, from Accessibility hit-tests (nothing is clicked).
    static func grabProbe(_ args: [String]) {
        guard let wid = args.first.flatMap(UInt32.init), let before = cgWindows()[wid] else { say("usage: grab-probe <wid>"); return }
        NSRunningApplication(processIdentifier: before.pid)?.activate()
        usleep(900_000)
        guard let w = cgWindows()[wid] else { return }
        let system = AXUIElementCreateSystemWide()
        say("window \(w.bounds)")
        for dy in [4, 8, 14, 22, 30] as [CGFloat] {
            var line: [String] = []
            for i in stride(from: 0, through: 20, by: 1) {
                let x = w.bounds.minX + w.bounds.width * CGFloat(i) / 20
                var element: AXUIElement?
                guard AXUIElementCopyElementAtPosition(system, Float(x), Float(w.bounds.minY + dy), &element) == .success,
                      let element else { line.append("-"); continue }
                var actions: CFArray?
                AXUIElementCopyActionNames(element, &actions)
                let press = ((actions as? [String]) ?? []).contains("AXPress") ? "*" : ""
                line.append((axString(element, kAXRoleAttribute) ?? "?").replacingOccurrences(of: "AX", with: "") + press)
            }
            say("dy \(Int(dy)): " + line.joined(separator: " "))
        }
    }

    static func mcDump(stay: Bool) {
        let nodes = openMissionControl()
        printNodes(nodes)
        if !stay { escape() }
    }

    static func mcWindow(_ args: [String]) {
        guard args.count == 2, let n = Int(args[1]) else { say("usage: mc-window <title part> <n>"); return }
        let part = args[0].lowercased()
        let nodes = openMissionControl()
        guard let thumb = missionControlWindows(nodes).first(where: { $0.title.lowercased().contains(part) }),
              let target = desktopButton(nodes, n)
        else { say("thumbnail or desktop button not found; run mc-dump"); escape(); return }
        say("drag \(thumb.role) \"\(thumb.title)\" \(thumb.frame!) -> \(target.title) \(target.frame!)")
        let cursor = currentCursor()
        drag(from: center(thumb.frame!), to: center(target.frame!))
        usleep(800_000)
        escape()
        usleep(600_000)
        post(.mouseMoved, cursor)
    }

    static func mcSpace(_ args: [String]) {
        guard args.count >= 2, let from = Int(args[0]), let to = Int(args[1]) else { say("usage: mc-space <from> <to> [dx]"); return }
        let dx = args.count > 2 ? CGFloat(Double(args[2]) ?? 0) : 0
        let before = spaces().filter { $0.type == 0 }.map(\.id)
        let nodes = openMissionControl()
        guard let a = desktopButton(nodes, from), let b = desktopButton(nodes, to) else {
            say("desktop buttons not found; run mc-dump"); escape(); return
        }
        say("drag \(a.title) \(a.frame!) -> \(b.title) \(b.frame!)")
        let cursor = currentCursor()
        let drop = CGPoint(x: center(b.frame!).x + dx, y: center(b.frame!).y)
        say("drop at \(drop)")
        drag(from: center(a.frame!), to: drop, steps: 40)
        usleep(800_000)
        escape()
        usleep(600_000)
        post(.mouseMoved, cursor)
        say("user Space order before: \(before)")
        say("user Space order after:  \(spaces().filter { $0.type == 0 }.map(\.id))")
    }

    static func skylight(_ args: [String]) {
        guard args.count == 2, let wid = UInt32(args[0]), let target = UInt64(args[1]) else {
            say("usage: skylight <wid> <space id>"); return
        }
        say("symbols: move=\(moveDirect != nil) add=\(addToSpaces != nil) remove=\(removeFromSpaces != nil)")
        let before = spacesOf(wid)
        say("before: \(before)")
        moveDirect?(cid, [NSNumber(value: wid)] as CFArray, target)
        usleep(300_000)
        say("after SLSMoveWindowsToManagedSpace: \(spacesOf(wid))")
        addToSpaces?(cid, [NSNumber(value: wid)] as CFArray, [NSNumber(value: target)] as CFArray)
        usleep(300_000)
        say("after CGSAddWindowsToSpaces: \(spacesOf(wid))")
        let old = before.filter { $0 != target }.map { NSNumber(value: $0) }
        if !old.isEmpty {
            removeFromSpaces?(cid, [NSNumber(value: wid)] as CFArray, old as CFArray)
            usleep(300_000)
            say("after CGSRemoveWindowsFromSpaces: \(spacesOf(wid))")
        }
    }

    /// Runs one command; `args` are the words after the log file.
    public static func run(_ args: [String], output: @escaping (String) -> Void = { print($0) }) {
        say = output
        switch args.first {
        case "info": info()
        case "titlebar": titlebar(Array(args.dropFirst()))
        case "key": keyOnly(Array(args.dropFirst()))
        case "grab-probe": grabProbe(Array(args.dropFirst()))
        case "press":
            // press <key code> <flags hex>: any shortcut, e.g. 3 140000 = Ctrl+Cmd+F.
            if args.count == 3, let code = CGKeyCode(args[1]), let raw = UInt64(args[2], radix: 16) {
                key(HotKey(enabled: true, keyCode: code, flags: CGEventFlags(rawValue: raw)))
                usleep(1_200_000)
                say("current=\(activeSpace(cid))")
            }
        case "mc-dump": mcDump(stay: args.contains("--stay"))
        case "mc-window": mcWindow(Array(args.dropFirst()))
        case "mc-space": mcSpace(Array(args.dropFirst()))
        case "skylight": skylight(Array(args.dropFirst()))
        default:
            say("commands: info | titlebar <wid> <n|left|right|+k|-k> [dx dy] | mc-dump [--stay] | mc-window <title part> <n> | mc-space <from> <to> | skylight <wid> <space id>")
        }
    }
}
