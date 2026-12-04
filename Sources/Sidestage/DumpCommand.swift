import AppKit
import SidestageCore
import SidestageSystem

@MainActor
enum DumpCommand {
    private struct StripReport: Encodable {
        var pinned: [AppGroupItem]
        var recent: [AppGroupItem]
        var fullScreen: [FullScreenItem]
    }

    private struct Report: Encodable {
        var accessibilityTrusted: Bool
        var stageManagerEnabled: Bool?
        var missingSymbols: [String]
        var spaces: [SpaceDescriptor]
        var currentSpace: SpaceInfo?
        var settings: SidestageSettings
        var snapshot: SystemSnapshot
        var looseWindows: [WindowInfo]
        var items: [AppGroupItem]
        var strip: StripReport
    }

    /// Prints the snapshot + strip JSON to stdout; returns the process exit code.
    static func run() -> Int32 {
        let inventory = SystemWindowInventory()
        let reader = SystemStageReader()
        let builder = SnapshotBuilder(
            inventory: inventory, stageReader: reader, frontOrder: SystemFrontOrderSource())
        let snapshot = builder.build()
        let settings = SettingsStore(readOnly: true).settings
        var engine = StripEngine()
        let output = engine.update(snapshot: snapshot, settings: settings)
        let report = Report(
            accessibilityTrusted: AccessibilityPermission.isTrusted,
            stageManagerEnabled: reader.isStageManagerEnabled,
            missingSymbols: PrivateAPI.missingSymbols,
            spaces: inventory.spaces(),
            currentSpace: inventory.currentSpace(),
            settings: settings,
            snapshot: snapshot,
            looseWindows: inventory.looseWindows(),
            items: output.items,
            strip: StripReport(
                pinned: output.strip.pinned.compactMap(\.appGroup),
                recent: output.strip.recent.compactMap(\.appGroup),
                fullScreen: output.strip.pinned.compactMap(\.fullScreen)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(report)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
            return 0
        } catch {
            FileHandle.standardError.write(Data("dump failed: \(error)\n".utf8))
            return 1
        }
    }
}
