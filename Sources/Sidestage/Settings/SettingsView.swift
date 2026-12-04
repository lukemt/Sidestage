import AppKit
import SidestageCore
import SwiftUI

/// The settings form. Every change goes through `store.settings`, so it applies live.
struct SettingsView: View {
    @Bindable var store: SettingsStore
    @State private var launchEnabled = false
    @State private var launchError: String?

    var body: some View {
        Form {
            Section {
                Stepper(
                    "Recent items: \(store.settings.maxRecent)",
                    value: $store.settings.maxRecent,
                    in: 0...20
                )
                Toggle("Show apps from other Spaces", isOn: $store.settings.showOtherSpaces)
                LabeledContent(
                    "Other-Space opacity: \(Int((store.settings.effectiveOtherSpaceOpacity * 100).rounded())) %"
                ) {
                    Slider(
                        value: $store.settings.otherSpaceOpacity,
                        in: SidestageSettings.otherSpaceOpacityRange, step: 0.05
                    )
                    .frame(width: 200)
                }
                .disabled(!store.settings.showOtherSpaces)
                Toggle("Show desktop numbers", isOn: $store.settings.showSpaceNumbers)
                    .disabled(!store.settings.showOtherSpaces)
                Toggle("Show windows without a stage", isOn: $store.settings.showLooseWindows)
                Picker("Their place", selection: $store.settings.looseWindowsPosition) {
                    Text("Above the strip").tag(LooseWindowsPosition.top)
                    Text("Below the strip").tag(LooseWindowsPosition.bottom)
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

            Section("Pinned items") {
                if store.pinnedKeys.isEmpty {
                    Text("Right-click an item in the strip to pin it.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.pinnedKeys, id: \.self) { key in
                        PinnedRow(key: key) {
                            store.unpin(key)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .onAppear {
            launchEnabled = LaunchAtLogin.isEnabled
        }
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
            store.settings.launchAtLogin = LaunchAtLogin.isEnabled
            launchEnabled = LaunchAtLogin.isEnabled
            launchError = nil
        } catch {
            launchError = error.localizedDescription
            launchEnabled = LaunchAtLogin.isEnabled
        }
    }
}

/// One pinned item: the icons and names of its apps, plus a remove button.
private struct PinnedRow: View {
    let key: ItemKey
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
            Button(action: onRemove) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .help("Unpin")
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

private extension MultiWindowClick {
    var settingsLabel: String {
        switch self {
        case .automatic: "Automatic (App Exposé)"
        case .windowList: "Window list"
        case .activateThenChoose: "Activate, then choose"
        }
    }
}
