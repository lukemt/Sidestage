import AppKit
import Observation
import SidestageCore

/// Persisted user settings (DESIGN.md "Settings"). Owns the pinned order through `RankStore`.
@MainActor
@Observable
final class SettingsStore {
    nonisolated static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sidestage/settings.json")
    }

    @ObservationIgnored let fileURL: URL
    @ObservationIgnored let isReadOnly: Bool
    @ObservationIgnored let log: Log

    /// Assigning a different value persists (unless read-only) and then calls onChange; equal values are ignored.
    var settings: SidestageSettings {
        didSet {
            guard settings != oldValue else { return }
            if !isReadOnly { save() }
            guard !isSilent else { return }
            onChange?(settings)
            for observer in observers { observer(settings) }
        }
    }

    /// The strip model's hook (one closure). Further listeners use `addObserver`.
    @ObservationIgnored var onChange: ((SidestageSettings) -> Void)?
    @ObservationIgnored private var observers: [(SidestageSettings) -> Void] = []
    /// Set while `saveOrder` stores the order: the change is saved but not announced.
    @ObservationIgnored private var isSilent = false

    /// Adds a listener called after `onChange` on every change. Listeners live as long as the
    /// store; capture weakly.
    func addObserver(_ observer: @escaping (SidestageSettings) -> Void) {
        observers.append(observer)
    }

    /// `dock`, when given, fills the fixed order with the Dock's apps the first time (rule 11).
    init(
        fileURL: URL = SettingsStore.defaultFileURL, readOnly: Bool = false, log: Log = .shared,
        dock: DockAppsSource? = nil
    ) {
        self.log = log
        self.fileURL = fileURL
        self.isReadOnly = readOnly
        var loaded = SettingsStore.load(from: fileURL, warnOnFailure: !readOnly, log: log)
        var seeded = false
        if let dock, !loaded.orderSeeded {
            loaded.order = ItemOrder.seeded(loaded.order, dock: dock.persistentAppIDs())
            loaded.orderSeeded = true
            seeded = true
            log.write("ORDER seeded: \(loaded.order.map(\.rawValue).joined(separator: ","))")
        }
        self.settings = loaded
        if seeded, !readOnly { save() }
    }

    // MARK: - Order and pins (rule 11)

    /// Stores the fixed order without announcing a settings change: the strip that hands it
    /// over has already used it, and a change would only make it compose again.
    func saveOrder(_ order: [ItemKey]) {
        isSilent = true
        settings.order = order
        isSilent = false
    }

    /// Pins `key` at `level`, or unpins it with nil.
    func setPin(_ key: ItemKey, _ level: PinLevel?) {
        settings.pins[key] = level
    }

    var pinnedKeys: [ItemKey] {
        RankStore(ranks: settings.pinnedRanks).orderedKeys
    }

    func isPinned(_ key: ItemKey) -> Bool {
        RankStore(ranks: settings.pinnedRanks).contains(key)
    }

    func pin(_ key: ItemKey) {
        var store = RankStore(ranks: settings.pinnedRanks)
        guard !store.contains(key) else { return }
        store.pin(key)
        settings.pinnedRanks = store.ranks
    }

    func unpin(_ key: ItemKey) {
        var store = RankStore(ranks: settings.pinnedRanks)
        guard store.contains(key) else { return }
        store.unpin(key)
        settings.pinnedRanks = store.ranks
        settings.fullSizePins.removeAll { $0 == key }
    }

    /// Rule 9a: the pinned item never shrinks.
    func keepsFullSize(_ key: ItemKey) -> Bool {
        settings.fullSizePins.contains(key)
    }

    func toggleFullSize(_ key: ItemKey) {
        if keepsFullSize(key) {
            settings.fullSizePins.removeAll { $0 == key }
        } else {
            settings.fullSizePins.append(key)
        }
    }

    func movePinned(_ key: ItemKey, before target: ItemKey) {
        movePinned(key, relativeTo: target, offset: 0)
    }

    func movePinned(_ key: ItemKey, after target: ItemKey) {
        movePinned(key, relativeTo: target, offset: 1)
    }

    /// Moves a pinned key so that it sits `offset` places after the index of `target` in the
    /// order without `key` (offset 0 = before target, 1 = after target).
    private func movePinned(_ key: ItemKey, relativeTo target: ItemKey, offset: Int) {
        guard key != target else { return }
        var store = RankStore(ranks: settings.pinnedRanks)
        guard store.contains(key), store.contains(target) else { return }
        let list = store.orderedKeys.filter { $0 != key }
        guard let targetIndex = list.firstIndex(of: target) else { return }
        store.move(key, to: targetIndex + offset)
        settings.pinnedRanks = store.ranks
    }

    // MARK: - Persistence

    private static func load(from url: URL, warnOnFailure: Bool, log: Log) -> SidestageSettings {
        guard FileManager.default.fileExists(atPath: url.path) else { return .default }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(SidestageSettings.self, from: data)
        } catch {
            if warnOnFailure {
                log.write("warning: settings unreadable at \(url.path), using defaults: \(error)")
            }
            return .default
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            log.write("error: failed to save settings to \(fileURL.path): \(error)")
        }
    }
}
