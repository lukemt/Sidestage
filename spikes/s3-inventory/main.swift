// Spike S3: which window-server query + filter gives "real app windows on the
// current Space", including Stage Manager overflow stages and minimized windows?
// Read-only. Build: swiftc -O main.swift -o s3 && ./s3
import AppKit
import CoreGraphics

let RTLD_DEFAULT_H = UnsafeMutableRawPointer(bitPattern: -2)

func sym<T>(_ name: String, _ type: T.Type) -> T {
    guard let p = dlsym(RTLD_DEFAULT_H, name) else { fatalError("missing symbol \(name)") }
    return unsafeBitCast(p, to: type)
}

_ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

typealias CID = Int32
let CGSMainConnectionID = sym("CGSMainConnectionID", (@convention(c) () -> CID).self)
let CGSGetActiveSpace = sym("CGSGetActiveSpace", (@convention(c) (CID) -> UInt64).self)
let CGSCopyManagedDisplaySpaces = sym("CGSCopyManagedDisplaySpaces", (@convention(c) (CID) -> Unmanaged<CFArray>).self)
let CGSCopyWindowsWithOptionsAndTags = sym(
    "CGSCopyWindowsWithOptionsAndTags",
    (@convention(c) (CID, UInt32, CFArray, UInt32, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Unmanaged<CFArray>?).self)
let SLSWindowQueryWindows = sym("SLSWindowQueryWindows", (@convention(c) (CID, CFArray, Int32) -> Unmanaged<CFTypeRef>?).self)
let SLSWindowQueryResultCopyWindows = sym("SLSWindowQueryResultCopyWindows", (@convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?).self)
let SLSWindowIteratorAdvance = sym("SLSWindowIteratorAdvance", (@convention(c) (CFTypeRef) -> Bool).self)
let SLSWindowIteratorGetWindowID = sym("SLSWindowIteratorGetWindowID", (@convention(c) (CFTypeRef) -> UInt32).self)
let SLSWindowIteratorGetPID = sym("SLSWindowIteratorGetPID", (@convention(c) (CFTypeRef) -> Int32).self)
let SLSWindowIteratorGetLevel = sym("SLSWindowIteratorGetLevel", (@convention(c) (CFTypeRef) -> Int32).self)
let SLSWindowIteratorGetParentID = sym("SLSWindowIteratorGetParentID", (@convention(c) (CFTypeRef) -> UInt32).self)
let SLSWindowIteratorGetTags = sym("SLSWindowIteratorGetTags", (@convention(c) (CFTypeRef) -> UInt64).self)
let SLSWindowIteratorGetAttributes = sym("SLSWindowIteratorGetAttributes", (@convention(c) (CFTypeRef) -> UInt64).self)

let cid = CGSMainConnectionID()
let active = CGSGetActiveSpace(cid)

// --- Space topology
var allSpaces: [(id: UInt64, type: Int)] = []
let displays = CGSCopyManagedDisplaySpaces(cid).takeRetainedValue() as! [[String: Any]]
for d in displays {
    let cur = (d["Current Space"] as? [String: Any])?["id64"] as? UInt64
    print("display \(d["Display Identifier"] ?? "?") current=\(cur.map(String.init) ?? "?")")
    for s in (d["Spaces"] as? [[String: Any]]) ?? [] {
        let id = (s["id64"] as? NSNumber)?.uint64Value ?? 0
        let type = (s["type"] as? NSNumber)?.intValue ?? -1
        allSpaces.append((id, type))
    }
}
print("active space = \(active); all spaces = \(allSpaces.map { "\($0.id)(type \($0.type))" }.joined(separator: ", "))\n")

func windows(space: UInt64, options: UInt32) -> [UInt32] {
    var set: UInt64 = 0, clear: UInt64 = 0
    let arr = CGSCopyWindowsWithOptionsAndTags(cid, 0, [NSNumber(value: space)] as CFArray, options, &set, &clear)
    return (arr?.takeRetainedValue() as? [NSNumber])?.map { $0.uint32Value } ?? []
}

struct Row { var wid: UInt32; var pid: Int32; var level: Int32; var parent: UInt32; var tags: UInt64; var attrs: UInt64 }

func query(_ wids: [UInt32]) -> [UInt32: Row] {
    var out: [UInt32: Row] = [:]
    guard !wids.isEmpty,
          let q = SLSWindowQueryWindows(cid, wids.map { NSNumber(value: $0) } as CFArray, Int32(wids.count))?.takeRetainedValue(),
          let it = SLSWindowQueryResultCopyWindows(q)?.takeRetainedValue() else { return out }
    while SLSWindowIteratorAdvance(it) {
        let r = Row(wid: SLSWindowIteratorGetWindowID(it), pid: SLSWindowIteratorGetPID(it),
                    level: SLSWindowIteratorGetLevel(it), parent: SLSWindowIteratorGetParentID(it),
                    tags: SLSWindowIteratorGetTags(it), attrs: SLSWindowIteratorGetAttributes(it))
        out[r.wid] = r
    }
    return out
}

// --- Public list for cross-reference (owner name, onscreen flag, bounds)
var cg: [UInt32: [String: Any]] = [:]
for w in (CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]) ?? [] {
    if let n = w[kCGWindowNumber as String] as? NSNumber { cg[n.uint32Value] = w }
}

let apps = Dictionary(uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) })

func yabaiFilter(_ r: Row, minimizedToo: Bool) -> Bool {
    guard r.parent == 0, r.level == 0 else { return false }
    let a = (r.attrs & 0x2) != 0 || (r.tags & 0x0400_0000_0000_0000) != 0
    let b = (r.tags & 0x1) != 0 || ((r.tags & 0x2) != 0 && (r.tags & 0x8000_0000) != 0)
    if a && b { return true }
    return minimizedToo && (r.tags & 0x1000_0000_0000_0000) != 0 && b
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }

func report(space: UInt64) {
    let vis = Set(windows(space: space, options: 0x2))
    let all = windows(space: space, options: 0x7)
    let rows = query(all)
    print("== space \(space): 0x2 -> \(vis.count) windows, 0x7 -> \(all.count) windows, query rows \(rows.count)")
    print(pad("wid", 7), pad("app", 22), pad("policy", 7), pad("lvl", 5), pad("par", 6), pad("attrs", 8), pad("tags", 19),
          pad("0x2", 4), pad("onscr", 6), pad("min", 4), pad("hid", 4), pad("yab", 4), pad("yab+m", 6), "bounds")
    var qualifying: [String: Int] = [:]
    for wid in all {
        guard let r = rows[wid] else { continue }
        let app = apps[r.pid]
        // Only show candidates worth reasoning about: level 0, no parent.
        guard r.level == 0, r.parent == 0 else { continue }
        let name = app?.localizedName ?? (cg[wid]?[kCGWindowOwnerName as String] as? String) ?? "pid \(r.pid)"
        let policy: String = app.map { $0.activationPolicy == .regular ? "reg" : ($0.activationPolicy == .accessory ? "acc" : "proh") } ?? "?"
        let onscreen = (cg[wid]?[kCGWindowIsOnscreen as String] as? Bool) == true
        var b = ""
        if let bd = cg[wid]?[kCGWindowBounds as String] as? [String: Any] {
            b = "\(bd["X"] ?? "?"),\(bd["Y"] ?? "?") \(bd["Width"] ?? "?")x\(bd["Height"] ?? "?")"
        }
        let minimized = (r.tags & (1 << 60)) != 0, hidden = (r.tags & (1 << 39)) != 0
        let y = yabaiFilter(r, minimizedToo: false), ym = yabaiFilter(r, minimizedToo: true)
        print(pad(String(wid), 7), pad(name, 22), pad(policy, 7), pad(String(r.level), 5), pad(String(r.parent), 6),
              pad(String(r.attrs, radix: 16), 8), pad(String(r.tags, radix: 16), 19),
              pad(vis.contains(wid) ? "y" : "-", 4), pad(onscreen ? "y" : "-", 6), pad(minimized ? "y" : "-", 4),
              pad(hidden ? "y" : "-", 4), pad(y ? "y" : "-", 4), pad(ym ? "y" : "-", 6), b)
        if ym, policy == "reg" { qualifying[name, default: 0] += 1 }
    }
    print("   qualifying regular apps (yabai filter + minimized): \(qualifying.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: ", "))\n")
}

for s in allSpaces { report(space: s.id) }
