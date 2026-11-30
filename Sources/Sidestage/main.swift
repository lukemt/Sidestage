import AppKit
import SidestageSystem

if CommandLine.arguments.contains("--dump") {
    let code = MainActor.assumeIsolated { DumpCommand.run() }
    exit(code)
}

if CommandLine.arguments.contains("--dump-rejected") || CommandLine.arguments.contains("--dump-windows") {
    MainActor.assumeIsolated {
        let all = CommandLine.arguments.contains("--dump-windows")
        for line in SystemWindowInventory().rejectedWindowsReport(includeAccepted: all) { print(line) }
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
