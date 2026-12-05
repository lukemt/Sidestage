// Spike S16: can we see that the screen is being captured, and by which app?
// Build: swiftc -O main.swift -o s16      Run: ./s16 [seconds]
// Prints, on every change: SLSIsScreenWatcherPresent and the sharing sessions of
// SLSharingSessionManager.
//
// Found (macOS 26.7): SLSIsScreenWatcherPresent follows a recording within 0.25 s both ways and
// ignores screenshots. Nothing names the capturing app: no window-server notification (types
// 1...4000, SLSRegisterNotifyProc and SLSRegisterConnectionNotifyProc) fires,
// SLSGetUserAccessibilityReportForPid returns nil for every pid, the sharing sessions stay
// empty, and Control Center's menu-bar item only says "Screen Recording is in use".

import AppKit
import Foundation

let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
func sym<T>(_ name: String, _: T.Type) -> T? {
    guard let p = dlsym(skylight, name) else { print("missing \(name)"); return nil }
    return unsafeBitCast(p, to: T.self)
}

let isWatcherPresent = sym("SLSIsScreenWatcherPresent", (@convention(c) () -> Bool).self)

let start = Date()
func stamp() -> String { String(format: "%6.2f", Date().timeIntervalSince(start)) }
_ = NSApplication.shared

func sessions() -> String {
    guard let cls = NSClassFromString("SLSharingSessionManager") as? NSObject.Type,
          let manager = cls.perform(NSSelectorFromString("shared"))?.takeUnretainedValue() as? NSObject,
          let all = manager.perform(NSSelectorFromString("copyAllSessions"))?.takeRetainedValue()
    else { return "n/a" }
    guard let list = all as? [NSObject] else { return "\(all)" }
    return "[" + list.map { s in
        let title = s.value(forKey: "title") as? String ?? "?"
        let type = s.value(forKey: "type") as? Int ?? -1
        return "\(title)/type\(type)"
    }.joined(separator: ", ") + "]"
}

var last = ""
let seconds = Double(CommandLine.arguments.dropFirst().first ?? "") ?? 120
let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
    let line = "watcher=\(isWatcherPresent?() ?? false) sessions=\(sessions())"
    if line != last { last = line; print("\(stamp()) \(line)") }
    if Date().timeIntervalSince(start) > seconds { exit(0) }
}
setvbuf(stdout, nil, _IOLBF, 0)
print("\(stamp()) started")
RunLoop.main.run()
