import AppKit

if CommandLine.arguments.contains("--dump") {
    let code = MainActor.assumeIsolated { DumpCommand.run() }
    exit(code)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
