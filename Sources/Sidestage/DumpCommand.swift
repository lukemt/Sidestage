import AppKit
import SidestageCore
import SidestageSystem

@MainActor
enum DumpCommand {
    /// One live item (rule 20): exactly one of the optionals is set.
    private struct LiveReport: Encodable {
        var id: String
        var appGroup: AppGroupItem?
        var fullScreen: FullScreenItem?
        var status: StatusItem?
    }

    private struct StripReport: Encodable {
        var live: [LiveReport]
        /// The groups in the order they are drawn (rule 9), as item ids.
        var shown: [String]
        var groupStarts: [Int]
        /// Rule 9a: the ids drawn small, and the ones left out.
        var small: [String]
        var hidden: [String]
        /// The same items by kind, in full.
        var apps: [AppGroupItem]
        var fullScreen: [FullScreenItem]
    }

    private struct Report: Encodable {
        var accessibilityTrusted: Bool
        var stageManagerEnabled: Bool?
        var missingSymbols: [String]
        /// Rule 28: something records or shares the screen right now; nil when it cannot be told.
        var screenWatched: Bool?
        var spaces: [SpaceDescriptor]
        var currentSpace: SpaceInfo?
        var settings: SidestageSettings
        var snapshot: SystemSnapshot
        var looseWindows: [WindowInfo]
        var items: [AppGroupItem]
        /// The running app's statuses (`GET /v1/status`); nil when it cannot be reached.
        var statuses: [StatusReportEntry]?
        var strip: StripReport
    }

    /// Prints the snapshot + strip JSON to stdout; returns the process exit code.
    static func run() -> Int32 {
        let inventory = SystemWindowInventory()
        let reader = SystemStageReader()
        let builder = SnapshotBuilder(
            inventory: inventory, stageReader: reader, frontOrder: SystemFrontOrderSource(),
            dock: SystemDockAppsSource())
        let snapshot = builder.build()
        let settings = SettingsStore(readOnly: true).settings
        let statuses = runningStatuses(settings: settings)
        var resolved: [AppID: AppStatus] = [:]
        for entry in statuses ?? [] { resolved[entry.app] = entry.status }
        var engine = StripEngine()
        let output = engine.update(snapshot: snapshot, settings: settings, statuses: resolved)
        let report = Report(
            accessibilityTrusted: AccessibilityPermission.isTrusted,
            stageManagerEnabled: reader.isStageManagerEnabled,
            missingSymbols: PrivateAPI.missingSymbols,
            screenWatched: PrivateAPI.isScreenWatched(),
            spaces: inventory.spaces(),
            currentSpace: inventory.currentSpace(),
            settings: settings,
            snapshot: snapshot,
            looseWindows: inventory.looseWindows(),
            items: output.items,
            statuses: statuses,
            strip: StripReport(
                live: output.strip.live.map {
                    LiveReport(id: $0.id, appGroup: $0.appGroup, fullScreen: $0.fullScreen, status: $0.statusItem)
                },
                shown: output.strip.items.map(\.id),
                groupStarts: output.strip.groupStarts,
                small: output.strip.smallItems.sorted(),
                hidden: output.strip.hidden,
                apps: output.strip.items.compactMap(\.appGroup),
                fullScreen: output.strip.items.compactMap(\.fullScreen)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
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

    /// The statuses of the running app, asked over the local API; nil when it does not answer.
    private static func runningStatuses(settings: SidestageSettings) -> [StatusReportEntry]? {
        guard settings.apiEnabled, let token = APIToken.load() else { return nil }
        guard case .success(let reply) = LocalAPIClient.send(
            method: "GET", path: "/v1/status", port: settings.effectiveAPIPort, token: token,
            timeout: 2),
            reply.status == 200
        else { return nil }
        return (try? StatusReport.decoder().decode(StatusReport.self, from: reply.body))?.statuses
    }
}
