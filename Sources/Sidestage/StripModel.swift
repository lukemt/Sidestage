import AppKit
import Observation
import SidestageCore
import SidestageSystem

@MainActor
@Observable
final class StripModel: StripActionHandler {
    let state: StripViewState
    private(set) var strip: Strip
    private(set) var snapshot: SystemSnapshot?
    /// `snapshot` as the app items see it (rule 18: without full-screen windows that are items
    /// of their own). Clicks and badges resolve against it.
    @ObservationIgnored private var itemSnapshot: SystemSnapshot?
    @ObservationIgnored weak var menuAnchorView: NSView?
    @ObservationIgnored var onContentChange: (() -> Void)?
    @ObservationIgnored var openSettingsHandler: (() -> Void)?
    /// Rule 29: opens the board, or closes it.
    @ObservationIgnored var openBoardHandler: (() -> Void)?
    /// Rule 29: called whenever a snapshot was applied, while the board wants to follow.
    @ObservationIgnored var onSnapshotApplied: (() -> Void)?
    /// What the engine made of `snapshot`; the board is built from it.
    @ObservationIgnored private var lastOutput: StripEngine.Output?
    /// Test seam: when set, used instead of the NSMenu chooser.
    @ObservationIgnored var chooserPresenter: ((_ appID: AppID, _ windows: [WindowInfo], _ anchor: CGRect) -> Void)?
    /// The task running the most recent click action (tests await it).
    @ObservationIgnored private var lastSummary = ""
    @ObservationIgnored private(set) var lastActionTask: Task<Void, Never>?
    var showsPermissionWarning: Bool {
        get { state.showsPermissionWarning }
        set {
            guard newValue != state.showsPermissionWarning else { return }
            state.showsPermissionWarning = newValue
            onContentChange?()
        }
    }

    @ObservationIgnored private let services: StripServices
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let icons: IconProviding
    @ObservationIgnored private let log: Log
    @ObservationIgnored private let builder: SnapshotBuilder
    /// Rule 19: the app statuses; a change redraws the strip without reading the system.
    @ObservationIgnored let statusCenter: StatusCenter
    /// Rule 23: turns statuses into looks; its image cache redraws once an image arrives.
    @ObservationIgnored let looks: StatusLookResolver
    /// Test seam: opens a status's or announcement's `open` URL.
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Test seam: launches or activates an app (a click on a status item without `open`).
    @ObservationIgnored var launchApp: (AppID) -> Void = StripModel.launchOrActivate
    @ObservationIgnored private var engine = StripEngine()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastStripSignature: [StripSig]?
    @ObservationIgnored private var activeMenu: WindowListMenu?
    @ObservationIgnored private var pendingKey: SettleKey?
    @ObservationIgnored private var lastStages: [StageGroup] = []
    @ObservationIgnored private var crossSpaceActivationUntil: Date?
    @ObservationIgnored private var crossSpaceTarget: WindowID?
    /// The Space a cross-Space activation started from; readings of it are ignored meanwhile.
    @ObservationIgnored private var crossSpaceOrigin: SpaceID?
    @ObservationIgnored private var spaceChangedAt: Date?
    @ObservationIgnored private var settleDeadline: Date?
    /// Rule 13a: the Spaces whose strip the user showed (true) or hid with the handle. The
    /// others have their default: a full-screen Space hidden, a desktop shown.
    @ObservationIgnored private var shownOverride: [SpaceID: Bool] = [:]
    /// Rule 13a: brings a hidden strip out at the screen edge. Without one it stays hidden.
    @ObservationIgnored var peek: EdgePeekTracker? {
        didSet {
            peek?.isHeld = { [weak self] in self?.state.draggedID != nil }
            peek?.onChange = { [weak self] in
                guard let self else { return }
                log.write("PEEK out=\(peek?.isRevealed ?? false)")
                if publishVisibility() { onContentChange?() }
            }
        }
    }
    /// Rule 11a: the drag in progress.
    @ObservationIgnored private var dragSession: DragSession?
    @ObservationIgnored private var dragEndedAt: Date?

    /// Rule 11a: the item being dragged and the order as dragged so far.
    private struct DragSession {
        var itemID: String
        var key: ItemKey
        var order: [ItemKey]
    }

    private struct StripSig: Equatable {
        var key: ItemKey
        var isActive: Bool
        var multi: Bool
        var live = false
        var small = false
        var startsGroup = false
    }

    init(
        services: StripServices, settings: SettingsStore, icons: IconProviding, log: Log = .shared,
        statusCenter: StatusCenter? = nil, looks: StatusLookResolver? = nil
    ) {
        self.services = services
        self.settings = settings
        self.icons = icons
        self.log = log
        self.statusCenter = statusCenter ?? StatusCenter(log: log)
        self.looks = looks ?? StatusLookResolver(cache: StatusImageCache(log: log))
        self.builder = SnapshotBuilder(
            inventory: services.inventory, stageReader: services.stageReader,
            frontOrder: services.frontOrder, dock: services.dock)
        self.state = StripViewState()
        self.strip = .empty
        state.handler = self
        applyAppearance()
        self.statusCenter.onChange = { [weak self] in self?.reapply() }
        self.looks.cache.onLoad = { [weak self] in self?.reapply() }
    }

    // MARK: Lifecycle

    func start() {
        services.events.start { [weak self] event in self?.handle(event) }
        settings.onChange = { [weak self] _ in self?.settingsChanged() }
        refresh(force: true)
    }

    func stop() {
        services.events.stop()
        refreshTask?.cancel()
        refreshTask = nil
        lastActionTask?.cancel()
    }

    private func handle(_ event: WorkspaceEvent) {
        if event != .windowsChanged { log.write("EVENT \(event)") }
        if case .applicationActivated(let appID) = event { predictActivation(appID: appID) }
        if event == .activeSpaceChanged { showRememberedSpace() }
        scheduleRefresh()
    }

    // MARK: Space switch

    /// Stage Manager reports nothing usable for most of a second after a Space switch. The strip
    /// shows what it remembers of the new Space at once; the settled refresh confirms or corrects.
    private func showRememberedSpace() {
        if overviewIsShowing() { return }
        let snap = builder.build()
        expireCrossSpaceActivation()
        // Still on the Space a click is leaving: this event is not the arrival.
        if let origin = crossSpaceOrigin, snap.currentSpaceID == origin { return }
        let target = crossSpaceTarget
        crossSpaceTarget = nil
        crossSpaceActivationUntil = nil
        crossSpaceOrigin = nil
        guard snap.currentSpaceID != snapshot?.currentSpaceID else { return }
        spaceChangedAt = Date()
        // Full-screen Space, or no Stage Manager (rule 3a): the reading is right as it is.
        if snap.currentSpaceIsFullScreen || !snap.stageManagerEnabled {
            apply(snap)
            return
        }
        guard let remembered = engine.tracker.rememberedStages(for: snap, activeHint: target) else { return }
        var shown = snap
        shown.activeStage = remembered.active
        shown.axStages = remembered.parked
        log.write("REMEMBER space=\(snap.currentSpaceID) active=\(remembered.active)")
        apply(shown)
    }

    /// A cross-Space activation that never arrived stops shielding the strip.
    private func expireCrossSpaceActivation(now: Date = Date()) {
        guard let until = crossSpaceActivationUntil, now >= until else { return }
        crossSpaceActivationUntil = nil
        crossSpaceTarget = nil
        crossSpaceOrigin = nil
    }

    /// A reading that should not be published without confirmation.
    private func isSuspect(_ snap: SystemSnapshot) -> Bool {
        // Without Stage Manager nothing animates (rule 3a).
        if !snap.stageManagerEnabled { return false }
        if Self.looksMidSwap(snap, previous: snapshot, knownStages: lastStages) { return true }
        if engine.tracker.mergesRememberedStages(snap) { return true }
        // Just after a Space switch: no parked stages and several apps "active" is the animation.
        if let at = spaceChangedAt, Date().timeIntervalSince(at) < 1.2, snap.axStages.isEmpty {
            let byID = snap.windowsByID
            if Set(snap.activeStage.compactMap { byID[$0]?.appID }).count > 1 { return true }
        }
        return false
    }

    // MARK: Prediction

    /// Stage Manager needs up to a second before it reports the new stages after a swap, so the
    /// strip does not wait for it: when an app is activated (Cmd-Tab, Raycast, a click on the
    /// strip) the stage that app's front window was last seen in is shown as active at once.
    /// The settled refresh that follows confirms or corrects the guess.
    private func predictActivation(appID: AppID, windowID: WindowID? = nil) {
        // The app is being activated for a window on another Space: its window here (if any)
        // is not what comes to the front.
        if windowID == nil, let until = crossSpaceActivationUntil, Date() < until { return }
        guard let snapshot, !snapshot.currentSpaceIsFullScreen,
              let predicted = Self.predicted(
                  from: snapshot, stages: lastStages, appID: appID, windowID: windowID)
        else { return }
        log.write("PREDICT app=\(appID) active=\(predicted.activeStage)")
        pendingKey = nil
        apply(predicted)
    }

    /// `snapshot` with the stage holding `windowID` (or `appID`'s front-most current-Space window)
    /// made active and every other known stage parked. Nil when nothing would change or the
    /// target is unknown on this Space.
    static func predicted(
        from snapshot: SystemSnapshot, stages: [StageGroup], appID: AppID, windowID: WindowID?
    ) -> SystemSnapshot? {
        let byID = snapshot.windowsByID
        let target: WindowID
        if let windowID {
            target = windowID
        } else {
            let candidates = snapshot.currentSpaceWindows
                .filter { $0.appID == appID && !$0.isMinimized }
            // An app already in the active stage keeps it (the system raises within the stage).
            if candidates.contains(where: { snapshot.activeStage.contains($0.id) }) { return nil }
            guard let front = candidates.min(by: { $0.order < $1.order }) else { return nil }
            target = front.id
        }
        guard byID[target]?.spaceID == snapshot.currentSpaceID,
              let stage = stages.first(where: { $0.windowIDs.contains(target) }),
              Set(stage.windowIDs) != Set(snapshot.activeStage)
        else { return nil }
        var next = snapshot
        next.activeStage = stage.windowIDs
        next.axStages = stages.filter { $0 != stage }.map(\.windowIDs)
        return next
    }

    func scheduleRefresh(after delay: TimeInterval = 0.08) {
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled else { return }
            self?.refreshWhenSettled()
        }
    }

    /// Test seam; defaults to the real detector.
    @ObservationIgnored var overviewIsShowing: () -> Bool = { OverviewDetector.isShowing }

    // MARK: Settling

    /// While Stage Manager animates a stage swap it reports no parked stages (or stale ones), so
    /// every on-screen window looks like one big active stage for up to a second. Event-driven
    /// refreshes therefore publish only a state that two consecutive samples agree on and that
    /// does not look like a swap in progress. A real change that resembles one (the user merging
    /// stages by hand) is published once `settleTimeout` has passed.
    private static let settleInterval: TimeInterval = 0.1
    private static let settleTimeout: TimeInterval = 2.5

    private struct SettleKey: Equatable {
        var space: SpaceID
        var windows: [WindowID]
        var axStages: [[WindowID]]
        var activeStage: [WindowID]
        init(_ s: SystemSnapshot) {
            space = s.currentSpaceID
            windows = s.windows.map(\.id).sorted()
            axStages = s.axStages
            activeStage = s.activeStage
        }
    }

    private func refreshWhenSettled() {
        // Mission Control / App Exposé: nothing read now is meaningful. The poll picks up again
        // once it closes.
        if overviewIsShowing() { return }
        let snap = builder.build()
        guard snap != snapshot else {
            pendingKey = nil
            settleDeadline = nil
            return
        }
        let now = Date()
        // A click is taking us to another Space: anything read here before the switch would
        // only reshuffle the strip once more.
        expireCrossSpaceActivation(now: now)
        if crossSpaceActivationUntil != nil, snap.currentSpaceID == crossSpaceOrigin {
            scheduleRefresh(after: Self.settleInterval)
            return
        }
        let deadline = settleDeadline ?? now.addingTimeInterval(Self.settleTimeout)
        settleDeadline = deadline
        let key = SettleKey(snap)
        let agrees = key == pendingKey
        pendingKey = key
        // Without Stage Manager a reading is final at once: there is no animation to sit out.
        if snap.stageManagerEnabled, now < deadline && (!agrees || isSuspect(snap)) {
            scheduleRefresh(after: Self.settleInterval)
            return
        }
        pendingKey = nil
        settleDeadline = nil
        apply(snap)
    }

    /// True when `snap`'s active stage mixes windows that `previous` had in different stages,
    /// or when all parked stages vanished while the active stage grew.
    static func looksMidSwap(
        _ snap: SystemSnapshot, previous: SystemSnapshot?, knownStages: [StageGroup] = []
    ) -> Bool {
        guard let previous, previous.currentSpaceID == snap.currentSpaceID,
              !snap.currentSpaceIsFullScreen else { return false }
        if snap.axStages.isEmpty, !previous.axStages.isEmpty,
           snap.activeStage.count > previous.activeStage.count { return true }
        var stageOf: [WindowID: Int] = [:]
        for id in previous.activeStage { stageOf[id] = -1 }
        for (index, stage) in previous.axStages.enumerated() {
            for id in stage { stageOf[id] = index }
        }
        // Stages beyond Stage Manager's visible rows are missing from `axStages`; the tracked
        // stages know them.
        for (index, stage) in knownStages.enumerated() {
            for id in stage.windowIDs where stageOf[id] == nil { stageOf[id] = 1000 + index }
        }
        return Set(snap.activeStage.compactMap { stageOf[$0] }).count > 1
    }

    // MARK: Refresh

    func refresh(force: Bool = false) {
        if !force, overviewIsShowing() { return }
        let snap = builder.build()
        if !force && snap == snapshot { return }
        apply(snap)
    }

    /// Recomposes the strip from the snapshot already shown, for a change that is not in the
    /// system (a status, a status image). `refresh` would skip an unchanged snapshot. A settle
    /// cycle in progress goes on undisturbed.
    func reapply() {
        guard let snapshot else { return }
        apply(snapshot, endsSettling: false)
    }

    private func apply(_ snap: SystemSnapshot, endsSettling: Bool = true) {
        // Rule 11a: while an item is dragged nothing changes by itself under the pointer. The
        // system is read again when the drag ends.
        if dragSession != nil, snap != snapshot { return }
        // Whatever is published ends any settle cycle in progress; a stale deadline would let
        // the next mid-swap sample through.
        if endsSettling {
            pendingKey = nil
            settleDeadline = nil
        }
        let changed = snap != snapshot
        if let previous = snapshot, previous.stageManagerEnabled != snap.stageManagerEnabled {
            log.write("STAGEMANAGER enabled=\(snap.stageManagerEnabled)")
        }
        if let previous = snapshot, previous.dock != snap.dock {
            log.write("DOCK side=\(snap.dock.side.rawValue) autohides=\(snap.dock.autohides)")
        }
        snapshot = snap
        var output = engine.update(
            snapshot: snap, settings: settings.settings, statuses: statusCenter.resolved,
            order: dragSession?.order, dragged: dragSession?.itemID)
        // A status took the dragged item away (into the live section, or out of the strip).
        if let session = dragSession, !output.strip.items.contains(where: { $0.id == session.itemID }) {
            finishDrag()
            output = engine.update(
                snapshot: snap, settings: settings.settings, statuses: statusCenter.resolved)
        }
        strip = output.strip
        lastOutput = output
        // Rule 11: keys seen for the first time have their place now; remember it.
        if let order = output.order { settings.saveOrder(order) }
        itemSnapshot = output.itemSnapshot
        lastStages = output.items.flatMap(\.stages)
        if changed {
            let line = summary(of: snap)
            if line != lastSummary {
                lastSummary = line
                log.write(line)
            }
        }
        let sig = stripSignature()
        if sig != lastStripSignature {
            lastStripSignature = sig
            logStrip()
        }
        publish()
        onSnapshotApplied?()
    }

    private func stripSignature() -> [StripSig] {
        var result: [StripSig] = []
        let starts = Set(strip.groupStarts)
        for (items, live) in [(strip.live, true), (strip.items, false)] {
            for (index, item) in items.enumerated() {
                let group = item.appGroup
                result.append(
                    StripSig(
                        key: ItemKey(item.id), isActive: group?.isActive ?? false,
                        multi: group?.hasMultiWindowLook ?? false, live: live,
                        small: !live && strip.smallItems.contains(item.id),
                        startsGroup: !live && starts.contains(index)))
            }
        }
        for item in strip.loose {
            result.append(StripSig(key: ItemKey(item.id), isActive: false, multi: false))
        }
        for id in strip.hidden {
            result.append(StripSig(key: ItemKey("hidden:" + id), isActive: false, multi: false))
        }
        return result
    }

    private func summary(of snap: SystemSnapshot) -> String {
        var counts: [String: Int] = [:]
        for w in snap.windows { counts[w.appName, default: 0] += 1 }
        let apps = counts.sorted { $0.key < $1.key }.map { "\($0.key)×\($0.value)" }.joined(separator: ",")
        let stages = snap.axStages.map { "[" + $0.map(String.init).joined(separator: ",") + "]" }.joined(separator: ",")
        let active = snap.activeStage.map(String.init).joined(separator: ",")
        return "SNAPSHOT space=\(snap.currentSpaceID) fs=\(snap.currentSpaceIsFullScreen) "
            + (snap.stageManagerEnabled ? "" : "stageManager=off ")
            + "windows=\(snap.windows.count) current=\(snap.currentSpaceWindows.count) apps=[\(apps)] "
            + "axStages=[\(stages)] active=[\(active)] front=[\(snap.appFrontOrder.prefix(5).joined(separator: ","))]"
    }

    /// One line per strip change. Groups are `space:[items]` in the order drawn (`all` for the
    /// one group of all desktops); `!` marks the active item, `~` a small one.
    private func logStrip() {
        func label(_ item: StripItem) -> String {
            var text: String
            switch item {
            case .appGroup(let g):
                text = g.key.rawValue + (g.isActive ? "!" : "")
            case .fullScreen(let w):
                let own = snapshot?.currentSpaceIsFullScreen == true && w.spaceID == snapshot?.currentSpaceID
                text = "fullscreen:\(w.appID):\(w.windowID)" + (own ? "!" : "")
            case .status(let s):
                text = "status:" + s.appID
            }
            if strip.smallItems.contains(item.id) { text += "~" }
            return text
        }
        func space(_ item: StripItem) -> String {
            guard settings.settings.groupByDesktop else { return "all" }
            return groupSpace(of: item).map { String($0) } ?? "?"
        }
        let starts = Set(strip.groupStarts)
        var groups: [String] = []
        var members: [String] = []
        var groupLabel = ""
        func flush() {
            guard !members.isEmpty else { return }
            groups.append("\(groupLabel):[\(members.joined(separator: ","))]")
            members = []
        }
        for (index, item) in strip.items.enumerated() {
            if starts.contains(index) { flush() }
            if members.isEmpty { groupLabel = space(item) }
            members.append(label(item))
        }
        flush()
        let all = (strip.live + strip.items).compactMap(\.appGroup)
        let multi = all.filter(\.hasMultiWindowLook).map(\.key.rawValue)
        let line = "STRIP live=[\(strip.live.map(label).joined(separator: ","))] "
            + "groups=[\(groups.joined(separator: " "))] "
            + "hidden=[\(strip.hidden.joined(separator: ","))] "
            + "multi=[\(multi.joined(separator: ","))] "
            + "loose=[\(strip.loose.map(\.appID).joined(separator: ","))]"
        log.write(line)
    }

    /// Rule 9: the Space whose group `item` stands in; nil in the one list for all desktops.
    private func groupSpace(of item: StripItem) -> SpaceID? {
        guard settings.settings.groupByDesktop else { return nil }
        return item.appGroup?.spaceID ?? item.fullScreen?.spaceID
    }

    // MARK: Publishing

    private var clampedIconSize: Double {
        min(max(settings.settings.iconSize, StripLayout.iconSizeRange.lowerBound), StripLayout.iconSizeRange.upperBound)
    }

    /// Returns true when anything changed.
    @discardableResult
    private func applyAppearance() -> Bool {
        var changed = false
        if state.iconSize != clampedIconSize {
            state.iconSize = clampedIconSize
            changed = true
        }
        if state.background != settings.settings.background {
            state.background = settings.settings.background
            changed = true
        }
        if state.itemSpacing != settings.settings.effectiveItemSpacing {
            state.itemSpacing = settings.settings.effectiveItemSpacing
            changed = true
        }
        if state.otherSpaceOpacity != settings.settings.effectiveOtherSpaceOpacity {
            state.otherSpaceOpacity = settings.settings.effectiveOtherSpaceOpacity
            changed = true
        }
        if state.showsSpaceNumbers != settings.settings.showSpaceNumbers {
            state.showsSpaceNumbers = settings.settings.showSpaceNumbers
            changed = true
        }
        let looseAtTop = settings.settings.looseWindowsPosition == .top
        if state.looseAtTop != looseAtTop {
            state.looseAtTop = looseAtTop
            changed = true
        }
        return changed
    }

    private func publish() {
        var changed = applyAppearance()
        // Rule 13b.
        let edge = StripPlacement.edge(
            position: settings.settings.stripPosition, dock: snapshot?.dock ?? DockPlacement(),
            stageManager: snapshot?.stageManagerEnabled ?? false)
        if state.edge != edge {
            state.edge = edge
            changed = true
            log.write("EDGE \(edge.rawValue) position=\(settings.settings.stripPosition.rawValue)")
        }
        let size = CGFloat(clampedIconSize)
        let names = Dictionary(
            snapshot?.windows.map { ($0.appID, $0.appName) } ?? [], uniquingKeysWith: { first, _ in first })
        // Rule 23: the look of every app with a status.
        let statuses = statusCenter.resolved
        var lookOf: [AppID: StatusLook] = [:]
        for (app, status) in statuses {
            if let look = looks.look(for: status, app: app) { lookOf[app] = look }
        }
        func appLooks(_ apps: [AppID]) -> [StatusLook?] {
            apps.contains { lookOf[$0] != nil } ? apps.map { lookOf[$0] } : []
        }

        // Rule 10a: each group is a section; the one of the Space being shown is tinted.
        func section(_ item: StripItem) -> String {
            groupSpace(of: item).map(StripSection.space) ?? StripSection.list
        }
        let currentSection = settings.settings.groupByDesktop
            ? snapshot.map { StripSection.space($0.currentSpaceID) } : nil
        if state.currentSection != currentSection { state.currentSection = currentSection; changed = true }
        func model(_ id: String, _ g: AppGroupItem, live: Bool = false, section: String) -> StripItemViewModel {
            StripItemViewModel(
                id: id, key: g.key,
                icons: g.appIDs.map { icons.icon(for: $0, size: size) },
                appNames: g.appIDs.map { names[$0] ?? Self.appName(for: $0) },
                isActive: g.isActive, hasMultiWindowLook: g.hasMultiWindowLook,
                // Rule 20: a live item shows its pin but cannot change it.
                pin: settings.settings.pins[g.key],
                elsewhereBadge: elsewhereBadge(for: g),
                section: section,
                pileLayers: g.multiWindowCount == 2 ? 2 : 3,
                isLive: live,
                looks: appLooks(g.appIDs),
                isSmall: !live && strip.smallItems.contains(id))
        }
        func fullScreenModel(_ id: String, _ window: FullScreenItem, section: String, live: Bool) -> StripItemViewModel {
            StripItemViewModel(
                id: id, key: ItemKey(window.appID),
                icons: [icons.icon(for: window.appID, size: size)],
                appNames: [window.appName],
                // Rule 13: on its own full-screen Space the window's item is the active one.
                isActive: snapshot?.currentSpaceIsFullScreen == true
                    && window.spaceID == snapshot?.currentSpaceID,
                hasMultiWindowLook: false,
                section: section,
                fullScreenTitle: window.title ?? "",
                isLive: live,
                looks: appLooks([window.appID]),
                isSmall: !live && strip.smallItems.contains(id))
        }
        let loose = strip.loose.map {
            LooseItemViewModel(
                id: $0.id, icon: icons.icon(for: $0.appID, size: size),
                appName: $0.appName, windowCount: $0.windowIDs.count)
        }
        if state.loose != loose { state.loose = loose; changed = true }
        let live: [StripItemViewModel] = strip.live.map { item in
            switch item {
            case .appGroup(let group):
                return model(item.id, group, live: true, section: StripSection.live)
            case .fullScreen(let window):
                return fullScreenModel(item.id, window, section: StripSection.live, live: true)
            case .status(let status):
                // Rule 22: the plain app icon.
                return StripItemViewModel(
                    id: item.id, key: ItemKey(status.appID),
                    icons: [icons.icon(for: status.appID, size: size)],
                    appNames: [status.appName.isEmpty ? Self.appName(for: status.appID) : status.appName],
                    isActive: false, hasMultiWindowLook: false,
                    isLive: true, isStatusItem: true,
                    looks: appLooks([status.appID]))
            }
        }
        let shown: [StripItemViewModel] = strip.items.compactMap { item in
            switch item {
            case .appGroup(let group):
                return model(item.id, group, section: section(item))
            case .fullScreen(let window):
                return fullScreenModel(item.id, window, section: section(item), live: false)
            case .status:
                return nil
            }
        }
        if state.live != live { state.live = live; changed = true }
        if state.items != shown { state.items = shown; changed = true }
        if publishVisibility() { changed = true }
        if changed { onContentChange?() }
    }

    /// Rule 13a: the strip of the current Space is hidden.
    private var isHidden: Bool {
        guard let snapshot else { return false }
        return !(shownOverride[snapshot.currentSpaceID]
            ?? !(snapshot.currentSpaceIsFullScreen && settings.settings.hideInFullScreen))
    }

    /// Rule 13a: hidden, out at the edge, or shown. Also watches the edge only while the strip
    /// is hidden. Returns true when anything changed.
    private func publishVisibility() -> Bool {
        let hidden = isHidden
        peek?.revealDelay = settings.settings.effectiveRevealDelay
        let watching = hidden && !state.isEmpty
        if let peek, peek.isArmed != watching {
            log.write("PEEK watching=\(watching) space=\(snapshot?.currentSpaceID ?? 0)")
            peek.setArmed(watching)
        }
        let out = hidden && peek?.isRevealed == true
        let tab = !(snapshot?.currentSpaceIsFullScreen ?? false)
        var changed = false
        if state.isCollapsed != (hidden && !out) { state.isCollapsed = hidden && !out; changed = true }
        if state.isPeeking != out { state.isPeeking = out; changed = true }
        if state.showsEdgeTab != tab { state.showsEdgeTab = tab; changed = true }
        return changed
    }

    /// Display name of an app: the running app, else the installed bundle, else the id.
    static func appName(for appID: AppID) -> String {
        if let name = AppIdentity.runningApplication(for: appID)?.localizedName, !name.isEmpty { return name }
        if !appID.hasPrefix(AppIdentity.pidPrefix),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            return name
        }
        return appID
    }

    /// Opens the app (launching it if needed) and brings it forward.
    static func launchOrActivate(_ appID: AppID) {
        if appID.hasPrefix(AppIdentity.pidPrefix) {
            AppIdentity.runningApplication(for: appID)?.activate()
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else {
            AppIdentity.runningApplication(for: appID)?.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.shared.write("OPEN app=\(appID) failed: \(error)") }
        }
    }

    /// Badge for an item whose windows are all on other Spaces (it has no stage here): the
    /// number of their desktop, or an arrow when they are on several.
    private func elsewhereBadge(for item: AppGroupItem) -> String? {
        guard let itemSnapshot,
              let window = StripComposer.homeWindow(of: item, snapshot: itemSnapshot)
        else { return nil }
        let spaces = Set(item.elsewhereWindowIDs.compactMap { itemSnapshot.window($0)?.spaceID })
        if spaces.count > 1 { return "↗" }
        if window.spaceKind == .fullscreen { return "⤢" }
        return window.spaceIndex.map(String.init) ?? "↗"
    }

    private func settingsChanged() {
        if applyAppearance() { onContentChange?() }
        refresh(force: true)
    }

    // MARK: Click handling

    func click(itemID: String, anchor: CGRect) {
        // Rule 11a: letting go of a dragged item is no click.
        if dragSession != nil { return }
        if let ended = dragEndedAt, Date().timeIntervalSince(ended) < 0.3 { return }
        // The snapshot can be stale (stage switches inside Stage Manager fire no notification),
        // but a sample taken during a swap animation is worse than a stale one: it would replace
        // the clicked item before the click is resolved.
        if !overviewIsShowing() {
            let fresh = builder.build()
            if fresh != snapshot, !isSuspect(fresh) {
                apply(fresh)
            }
        }
        let clicked = strip.allItems.first(where: { $0.id == itemID })
        // Rule 24: the click takes the announcement's mark off the item; its link wins.
        if let clicked, openAnnouncement(of: clicked) { return }
        // Rule 22: a status item opens the status's link, else the app.
        if let status = clicked?.statusItem {
            openStatusItem(app: status.appID)
            return
        }
        // Rule 18: a full-screen window item goes to its window.
        if let window = clicked?.fullScreen {
            log.write("CLICK fullscreen app=\(window.appID) -> wid=\(window.windowID)")
            runActivation(windowID: window.windowID, appID: window.appID)
            return
        }
        guard let item = clicked?.appGroup, let snapshot = itemSnapshot
        else {
            log.write("CLICK unknown item=\(itemID)")
            return
        }
        let mode = settings.settings.multiWindowClick
        let action = ClickResolver.resolve(item, snapshot: snapshot, mode: mode)
        log.write(
            "CLICK item=\(item.key) active=\(item.isActive) multi=\(item.hasMultiWindowLook) "
                + "mode=\(mode.rawValue) -> \(describe(action))")
        switch action {
        case .none:
            break
        case .activateWindow(let wid):
            let appID = snapshot.window(wid)?.appID ?? item.appIDs[0]
            predictActivation(appID: appID, windowID: wid)
            runActivation(windowID: wid, appID: appID)
        case .nativeExpose(let app):
            // From a full-screen Space the Dock reports success and shows nothing. So go to a
            // desktop of the app first, through its front window there, then open Exposé.
            let door = ClickResolver.chooserWindows(for: app, snapshot: snapshot).first {
                $0.spaceKind == .user && !$0.isMinimized && (item.spaceID == nil || $0.spaceID == item.spaceID)
            }
            if snapshot.currentSpaceIsFullScreen, let door {
                log.write("EXPOSE app=\(app) from full screen: going through wid=\(door.id) space=\(door.spaceID)")
                runActivation(windowID: door.id, appID: app, then: (door.spaceID, { [weak self] in
                    self?.showExpose(app, snapshot: snapshot, anchor: anchor)
                }))
            } else {
                showExpose(app, snapshot: snapshot, anchor: anchor)
            }
        case .windowList(let app, let windows):
            presentChooser(app, windows, anchor)
        }
    }

    /// Native App Exposé; the own window list when the Dock refuses.
    private func showExpose(_ app: AppID, snapshot: SystemSnapshot, anchor: CGRect) {
        let ok = services.expose.showExpose(for: app)
        log.write("EXPOSE app=\(app) ok=\(ok)")
        if !ok {
            let windows = ClickResolver.chooserWindows(for: app, snapshot: snapshot)
            if !windows.isEmpty {
                log.write("EXPOSE fallback to chooser app=\(app)")
                presentChooser(app, windows, anchor)
            }
        }
        scheduleRefresh(after: 0.5)
    }

    /// Clears the `announce` statuses of the item's apps. Returns true when one of them had a
    /// link, which is then opened instead of the item's normal click.
    private func openAnnouncement(of item: StripItem) -> Bool {
        let apps: [AppID] = switch item {
        case .appGroup(let group): group.appIDs
        case .fullScreen(let window): [window.appID]
        case .status(let status): [status.appID]
        }
        var link: URL?
        for app in apps {
            guard let status = statusCenter.status(of: app, source: .announce) else { continue }
            if link == nil { link = status.open.flatMap(URL.init(string:)) }
            log.write("CLICK item=\(item.id) clears announcement app=\(app)")
            statusCenter.clear(app: app, source: .announce)
        }
        guard let link else { return false }
        log.write("CLICK item=\(item.id) -> open \(link.absoluteString)")
        openURL(link)
        return true
    }

    private func openStatusItem(app: AppID) {
        if let link = statusCenter.resolved[app]?.open.flatMap(URL.init(string:)) {
            log.write("CLICK status app=\(app) -> open \(link.absoluteString)")
            openURL(link)
        } else {
            log.write("CLICK status app=\(app) -> launch")
            launchApp(app)
        }
    }

    /// Test seam: the app id of Sidestage itself (its settings window is a loose window too).
    @ObservationIgnored var ownAppID: AppID = AppIdentity.appID(for: .current)

    func clickLoose(itemID: String) {
        guard let item = strip.loose.first(where: { $0.id == itemID }),
              let front = item.windowIDs.first
        else {
            log.write("CLICK unknown loose item=\(itemID)")
            return
        }
        log.write("CLICK loose app=\(item.appID) windows=\(item.windowIDs) -> wid=\(front)")
        activateLoose(windowID: front, appID: item.appID)
    }

    /// Brings a loose window forward (rule 17); Sidestage's own is its settings window.
    private func activateLoose(windowID front: WindowID, appID: AppID) {
        if appID == ownAppID {
            openSettingsHandler?()
            return
        }
        // A floating panel on another desktop does not pull the desktop along when raised. So
        // go there through a normal window of that desktop first, then raise the panel.
        if let snapshot, let window = snapshot.anyWindow(front),
           window.spaceID != snapshot.currentSpaceID,
           let door = Self.doorWindow(to: window, in: snapshot) {
            log.write("CLICK loose wid=\(front) is on space=\(window.spaceID): going through wid=\(door.id) app=\(door.appID)")
            runActivation(windowID: door.id, appID: door.appID, then: (window.spaceID, { [weak self] in
                guard let self else { return }
                let raised = await services.activator.activate(windowID: front, appID: appID)
                log.write("ACTIVATE loose wid=\(front) app=\(appID) ok=\(raised)")
            }))
        } else {
            runActivation(windowID: front, appID: appID)
        }
    }

    /// The normal window used to reach the desktop of a loose window: one of the same app if
    /// that desktop has one, else its front window. Nil when the desktop has no normal window.
    static func doorWindow(to loose: WindowInfo, in snapshot: SystemSnapshot) -> WindowInfo? {
        let there = snapshot.windows
            .filter { $0.spaceID == loose.spaceID && !$0.isMinimized }
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        return there.first { $0.appID == loose.appID } ?? there.first
    }

    private func describe(_ action: ClickAction) -> String {
        switch action {
        case .none: "none"
        case .activateWindow(let wid): "activateWindow(\(wid))"
        case .nativeExpose(let app): "nativeExpose(\(app))"
        case .windowList(let app, let windows): "windowList(\(app), \(windows.count) windows)"
        }
    }

    private func runActivation(
        windowID: WindowID, appID: AppID, then: (space: SpaceID, run: @MainActor () async -> Void)? = nil
    ) {
        if let snapshot, let window = snapshot.anyWindow(windowID), window.spaceID != snapshot.currentSpaceID {
            crossSpaceActivationUntil = Date().addingTimeInterval(1.5)
            crossSpaceTarget = windowID
            crossSpaceOrigin = snapshot.currentSpaceID
        }
        lastActionTask?.cancel()
        lastActionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let start = Date()
            let ok = await services.activator.activate(windowID: windowID, appID: appID)
            if Task.isCancelled {
                log.write("ACTIVATE wid=\(windowID) app=\(appID) superseded")
                return
            }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            log.write("ACTIVATE wid=\(windowID) app=\(appID) ok=\(ok) ms=\(ms)")
            if let then {
                // Wait for the desktop switch to finish, then do the rest there.
                var arrived = false
                for _ in 0..<20 {
                    if services.inventory.currentSpace()?.id == then.space { arrived = true; break }
                    try? await Task.sleep(for: .milliseconds(100))
                    if Task.isCancelled { return }
                }
                try? await Task.sleep(for: .milliseconds(arrived ? 350 : 0))
                if Task.isCancelled { return }
                log.write("ACTIVATE arrived=\(arrived) space=\(then.space)")
                await then.run()
            }
            scheduleRefresh(after: 0.05)
        }
    }

    private func presentChooser(_ appID: AppID, _ windows: [WindowInfo], _ anchor: CGRect) {
        if let chooserPresenter {
            chooserPresenter(appID, windows, anchor)
        } else if let view = menuAnchorView {
            let menu = WindowListMenu(windows: windows, snapshot: snapshot ?? SystemSnapshot(currentSpaceID: 0)) {
                [weak self] window in
                guard let self else { return }
                self.log.write("CHOOSE wid=\(window.id)")
                self.runActivation(windowID: window.id, appID: window.appID)
            }
            activeMenu = menu
            menu.popUp(beside: anchor, edge: state.edge, in: view)
        } else {
            log.write("CHOOSER no anchor")
        }
    }

    // MARK: Pins

    /// The key of a pinnable item; nil for live items (rule 20) and other kinds.
    private func key(of itemID: String) -> ItemKey? {
        guard !strip.live.contains(where: { $0.id == itemID }) else { return nil }
        return strip.allItems.first(where: { $0.id == itemID })?.appGroup?.key
    }

    func setPin(itemID: String, level: PinLevel?) {
        guard let key = key(of: itemID) else { return }
        log.write("PIN \(key) \(level?.rawValue ?? "off")")
        settings.setPin(key, level)
    }

    // MARK: Drag (rule 11a)

    func drag(itemID: String, from start: CGPoint, to location: CGPoint) {
        if dragSession == nil {
            // Only an app item below the live section has a place to change.
            guard strip.items.contains(where: { $0.id == itemID }), let key = key(of: itemID) else { return }
            dragSession = DragSession(itemID: itemID, key: key, order: settings.settings.order)
            state.dragOrigin = state.itemFrames[itemID] ?? CGRect(origin: start, size: .zero)
            state.dragTranslation = .zero
            state.draggedID = itemID
            log.write("DRAG \(key) lifted")
            // Its group now shows the order as it is, every small item at its own place.
            reapply()
        }
        guard let session = dragSession, session.itemID == itemID else { return }
        state.dragTranslation = CGSize(width: location.x - start.x, height: location.y - start.y)
        // A row is a column turned by a quarter: its geometry is read with x and y exchanged.
        let pointer = state.edge.isVertical ? location : CGPoint(x: location.y, y: location.x)
        guard let slots = dragSlots(for: session),
              let move = DragTarget.move(pointer: pointer, dragged: session.key, slots: slots)
        else { return }
        let order = move.after
            ? ItemOrder.moving(session.key, after: move.anchor, in: session.order)
            : ItemOrder.moving(session.key, before: move.anchor, in: session.order)
        guard order != session.order else { return }
        dragSession?.order = order
        reapply()
    }

    func endDrag() {
        guard dragSession != nil else { return }
        finishDrag()
        reapply()
        // Whatever the system did meanwhile.
        scheduleRefresh(after: 0)
    }

    /// Ends the drag and stores the order it made. The caller recomposes.
    private func finishDrag() {
        guard let session = dragSession else { return }
        dragSession = nil
        dragEndedAt = Date()
        state.draggedID = nil
        state.dragTranslation = .zero
        let moved = session.order != settings.settings.order
        log.write("DRAG \(session.key) dropped\(moved ? "" : " in place")")
        if moved { settings.saveOrder(session.order) }
    }

    /// The group of the dragged item as it is drawn right now, one slot per key; nil while the
    /// views have not been laid out for the order shown (their frames are from the one before).
    private func dragSlots(for session: DragSession) -> [DragTarget.Slot]? {
        guard let index = strip.items.firstIndex(where: { $0.id == session.itemID }) else { return nil }
        let group = strip.items[strip.groupRange(containing: index)]
        let frames = group.compactMap { state.itemFrames[$0.id] }.map {
            state.edge.isVertical ? $0 : CGRect(x: $0.minY, y: $0.minX, width: $0.height, height: $0.width)
        }
        guard frames.count == group.count, DragTarget.inReadingOrder(frames) else { return nil }
        var slots: [DragTarget.Slot] = []
        for (item, frame) in zip(group, frames) {
            let key = item.appGroup?.key ?? item.fullScreen.map { ItemKey($0.appID) } ?? ItemKey(item.id)
            if let last = slots.indices.last, slots[last].key == key {
                slots[last].frame = slots[last].frame.union(frame)
                slots[last].isSmall = false
            } else {
                slots.append(DragTarget.Slot(key: key, frame: frame, isSmall: strip.smallItems.contains(item.id)))
            }
        }
        return slots
    }

    // MARK: App actions

    /// Rule 13a: hides the strip on the current Space, or shows it there (also one that is
    /// out at the edge: it then stays).
    func toggleHidden() {
        guard let space = snapshot?.currentSpaceID else { return }
        shownOverride[space] = isHidden
        log.write("HIDE space=\(space) hidden=\(isHidden)")
        reapply()
    }

    /// Rule 28a.
    func toggleAnnouncementsWhileShared() {
        statusCenter.setAnnouncementsAllowedWhileShared(!statusCenter.announcementsAllowedWhileShared)
    }

    func openAccessibilitySettings() { AccessibilityPermission.openSystemSettings() }
    func openSettings() { openSettingsHandler?() }

    // MARK: Board (rule 29)

    func openBoard() { openBoardHandler?() }

    /// The board for the state the strip shows.
    func makeBoard() -> Board {
        guard let snapshot, let lastOutput else { return .empty }
        return BoardBuilder.build(
            output: lastOutput, snapshot: snapshot, settings: settings.settings,
            order: settings.settings.order)
    }

    /// A click on a window of the board: it comes forward, as after a click on its item.
    func activate(_ window: WindowInfo) {
        log.write("BOARD wid=\(window.id) app=\(window.appID) space=\(window.spaceID)")
        if snapshot?.looseWindows.contains(where: { $0.id == window.id }) == true {
            activateLoose(windowID: window.id, appID: window.appID)
        } else {
            runActivation(windowID: window.id, appID: window.appID)
        }
    }

    func quit() {
        log.write("QUIT")
        log.flush()
        NSApp.terminate(nil)
    }
}
