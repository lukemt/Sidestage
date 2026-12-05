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

if let index = CommandLine.arguments.firstIndex(of: "--dump-ax") {
    let arguments = CommandLine.arguments
    let rest = Array(arguments[(index + 1)...])
    AXDump.run(filter: rest.first ?? "com.google.Chrome", windowIDs: rest.dropFirst().compactMap { UInt32($0) })
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // An accessory app shows no menu bar, but AppKit still routes key equivalents through the
    // main menu: without an Edit menu, ⌘X/⌘C/⌘V/⌘A/⌘Z do nothing in Settings' text fields.
    app.mainMenu = makeKeyEquivalentMenu()
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}

/// The invisible main menu that gives text fields the standard editing shortcuts.
@MainActor
private func makeKeyEquivalentMenu() -> NSMenu {
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    editItem.submenu = edit
    let menu = NSMenu()
    menu.addItem(NSMenuItem(title: "Sidestage", action: nil, keyEquivalent: ""))
    menu.addItem(editItem)
    return menu
}
