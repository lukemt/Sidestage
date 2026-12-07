import AppKit
import SidestageCore
import SwiftUI

/// The settings form. Every change goes through `store.settings`, so it applies live.
struct SettingsView: View {
    @Bindable var store: SettingsStore
    @State private var launchEnabled = false
    @State private var launchError: String?
    @State private var newIgnoredApp = ""
    @State private var originsText = ""
    @State private var tokenCopied = false

    var body: some View {
        Form {
            Section {
                Stepper(
                    "Large items: \(store.settings.effectiveLargeCount)",
                    value: $store.settings.largeCount,
                    in: SidestageSettings.largeCountRange
                )
                Stepper(
                    "Small items: \(store.settings.effectiveSmallCount)",
                    value: $store.settings.smallCount,
                    in: SidestageSettings.smallCountRange
                )
                Text("The items used most recently are large, the next ones small; the rest are hidden until they are used again. Every item keeps its place.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Group by desktop", isOn: $store.settings.groupByDesktop)
                Text("One group per desktop, in the order of Mission Control. For desktops that stay where they are, turn off “Automatically rearrange Spaces based on most recent use” in System Settings → Desktop & Dock. To keep an app on one desktop, right-click its Dock icon → Options → Assign To.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LabeledContent(
                    "Other-Space opacity: \(Int((store.settings.effectiveOtherSpaceOpacity * 100).rounded())) %"
                ) {
                    Slider(
                        value: $store.settings.otherSpaceOpacity,
                        in: SidestageSettings.otherSpaceOpacityRange, step: 0.05
                    )
                    .frame(width: 200)
                }
                Toggle("Show desktop numbers", isOn: $store.settings.showSpaceNumbers)
                Toggle("Show windows without a stage", isOn: $store.settings.showLooseWindows)
                Picker("Their place", selection: $store.settings.looseWindowsPosition) {
                    Text("Above or left of the strip").tag(LooseWindowsPosition.top)
                    Text("Below or right of the strip").tag(LooseWindowsPosition.bottom)
                }
                .disabled(!store.settings.showLooseWindows)
                Toggle("Show full-screen windows", isOn: $store.settings.showFullScreenWindows)
                Picker("Multi-window click", selection: $store.settings.multiWindowClick) {
                    ForEach(MultiWindowClick.allCases, id: \.self) { click in
                        Text(click.settingsLabel).tag(click)
                    }
                }
            }

            Section {
                LabeledContent("Icon size: \(Int(store.settings.iconSize)) pt") {
                    Slider(value: $store.settings.iconSize, in: 32...64, step: 2)
                        .frame(width: 200)
                }
                Picker("Background", selection: $store.settings.background) {
                    Text("Glass").tag(StripBackground.glass)
                    Text("Plain").tag(StripBackground.plain)
                    Text("None").tag(StripBackground.none)
                }
                .pickerStyle(.segmented)
                LabeledContent("Icon gap: \(Int(store.settings.effectiveItemSpacing)) pt") {
                    Slider(
                        value: $store.settings.itemSpacing,
                        in: SidestageSettings.itemSpacingRange, step: 1
                    )
                    .frame(width: 200)
                }
                LabeledContent("Section gap: \(Int(store.settings.effectiveSectionSpacing)) pt") {
                    Slider(
                        value: $store.settings.sectionSpacing,
                        in: SidestageSettings.sectionSpacingRange, step: 2
                    )
                    .frame(width: 200)
                }
                Toggle("Line between sections", isOn: $store.settings.showSectionDivider)
                Picker("Position", selection: $store.settings.stripPosition) {
                    ForEach(StripPosition.allCases, id: \.self) { position in
                        Text(position.settingsLabel).tag(position)
                    }
                }
                Text("Automatic: the first free side of left, right, bottom. A side is taken by Stage Manager's own strip and by a Dock that is always shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Keep the strip above windows", isOn: $store.settings.stripAboveWindows)
                Toggle("Hide the strip in full screen", isOn: $store.settings.hideInFullScreen)
                LabeledContent(
                    "Reveal delay: \(Int((store.settings.effectiveRevealDelay * 1000).rounded())) ms"
                ) {
                    Slider(
                        value: $store.settings.revealDelay,
                        in: SidestageSettings.revealDelayRange, step: 0.05
                    )
                    .frame(width: 200)
                }
                Text("A hidden strip comes out when the pointer touches its screen edge, and goes back when the pointer leaves it. Its last row keeps it shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Launch at login", isOn: launchBinding)
                if let launchError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Status and calls") {
                Toggle("Highlight apps using the microphone", isOn: $store.settings.detectCalls)
                Toggle("Move apps in a call to the top", isOn: $store.settings.callsAtTop)
                Toggle("Highlight apps playing sound", isOn: $store.settings.detectSound)
                ForEach(store.settings.micIgnoredApps, id: \.self) { appID in
                    AppRow(appID: appID, help: "Show again") {
                        store.settings.micIgnoredApps.removeAll { $0 == appID }
                    }
                }
                .disabled(!detectsAudio)
                HStack {
                    TextField("Never show this app (bundle id)", text: $newIgnoredApp)
                        .onSubmit(addIgnoredApp)
                    Button("Add", action: addIgnoredApp)
                        .disabled(newIgnoredApp.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .disabled(!detectsAudio)

                Toggle("Tint the strip while the screen is shared", isOn: $store.settings.detectScreenSharing)
                Text("Announcements then only mark the app's icon, without text.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Accept status from apps", isOn: $store.settings.apiEnabled)
                Group {
                    TextField(
                        "Port (127.0.0.1)", value: $store.settings.apiPort,
                        format: .number.grouping(.never))
                    LabeledContent("Token") {
                        HStack {
                            Text(APIToken.defaultFileURL.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.head)
                            Button(tokenCopied ? "Copied" : "Copy token", action: copyToken)
                        }
                    }
                    TextField("Allowed web origins", text: $originsText, prompt: Text("none"))
                        .onSubmit(applyOrigins)
                    Text("Comma-separated, e.g. https://example.com; press Return to apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .disabled(!store.settings.apiEnabled)
            }

            Section("Kept items") {
                if store.pinnedKeys.isEmpty {
                    Text("Right-click an item in the strip to keep it there, or to keep it large.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.pinnedKeys, id: \.self) { key in
                        PinnedRow(
                            key: key,
                            level: Binding(
                                get: { store.settings.pins[key] ?? .small },
                                set: { store.setPin(key, $0) })
                        ) {
                            store.setPin(key, nil)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .frame(minHeight: 300, maxHeight: .infinity)
        .onAppear {
            launchEnabled = LaunchAtLogin.isEnabled
            originsText = store.settings.apiAllowedOrigins.joined(separator: ", ")
        }
        .onDisappear(perform: applyOrigins)
    }

    private var detectsAudio: Bool { store.settings.detectCalls || store.settings.detectSound }

    private func addIgnoredApp() {
        let appID = newIgnoredApp.trimmingCharacters(in: .whitespaces)
        guard !appID.isEmpty, !store.settings.micIgnoredApps.contains(appID) else { return }
        store.settings.micIgnoredApps.append(appID)
        newIgnoredApp = ""
    }

    private func applyOrigins() {
        let origins = originsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if origins != store.settings.apiAllowedOrigins { store.settings.apiAllowedOrigins = origins }
        originsText = origins.joined(separator: ", ")
    }

    private func copyToken() {
        guard let token = APIToken.load() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(token, forType: .string)
        tokenCopied = true
    }

    private var launchBinding: Binding<Bool> {
        Binding(
            get: { launchEnabled },
            set: { newValue in applyLaunchAtLogin(newValue) }
        )
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            launchEnabled = LaunchAtLogin.isEnabled
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchEnabled = LaunchAtLogin.isEnabled
        }
    }
}

/// One pinned item: the icons and names of its apps, what the pin keeps, and a remove button.
private struct PinnedRow: View {
    let key: ItemKey
    @Binding var level: PinLevel
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            let apps = key.appIDs
            if apps.isEmpty {
                Text("Unknown item").foregroundStyle(.secondary)
            } else {
                ForEach(apps, id: \.self) { appID in
                    let display = AppDisplay.resolve(appID)
                    Image(nsImage: display.icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 18, height: 18)
                }
                Text(apps.map { AppDisplay.resolve($0).name }.joined(separator: " + "))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            Picker("", selection: $level) {
                Text("In strip").tag(PinLevel.small)
                Text("Large").tag(PinLevel.large)
            }
            .labelsHidden()
            .fixedSize()
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Unpin")
        }
    }
}

/// One app of a list setting: icon, name and id, plus a remove button.
private struct AppRow: View {
    let appID: AppID
    let help: String
    let onRemove: () -> Void

    var body: some View {
        let display = AppDisplay.resolve(appID)
        HStack(spacing: 8) {
            Image(nsImage: display.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
            Text(display.name).lineLimit(1)
            Text(appID)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help(help)
        }
    }
}

/// Display name and icon of an app id: the running app, else the installed bundle, else a generic icon.
private struct AppDisplay {
    let name: String
    let icon: NSImage

    static func resolve(_ appID: AppID) -> AppDisplay {
        let generic = NSImage(named: NSImage.applicationIconName) ?? NSImage()
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first {
            return AppDisplay(
                name: running.localizedName ?? appID,
                icon: running.icon ?? generic)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            return AppDisplay(name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        return AppDisplay(name: appID, icon: generic)
    }
}

private extension StripPosition {
    var settingsLabel: String {
        switch self {
        case .automatic: "Automatic"
        case .left: "Left"
        case .right: "Right"
        case .top: "Top"
        case .bottom: "Bottom"
        }
    }
}

private extension MultiWindowClick {
    var settingsLabel: String {
        switch self {
        case .automatic: "Automatic (App Exposé)"
        case .windowList: "Window list"
        case .activateThenChoose: "Activate, then choose"
        }
    }
}
