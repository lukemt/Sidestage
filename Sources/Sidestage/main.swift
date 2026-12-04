import AppKit
import SidestageSystem

// `Sidestage status …` / `Sidestage announce …`: talk to the running app's local API.
if let command = CommandLine.arguments.dropFirst().first, command == "status" || command == "announce" {
    let code = MainActor.assumeIsolated { StatusCommand.run(Array(CommandLine.arguments.dropFirst())) }
    exit(code)
}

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
