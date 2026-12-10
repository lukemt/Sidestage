/// Wires the rules together: stage tracking, item building, recency stamping (rule 8), the
/// fixed order (rule 11) and strip composition. The system layer calls `update` once per snapshot.
public struct StripEngine: Sendable, Hashable {
    public var tracker: StageTracker
    /// Rule 8: when each item was last used on its desktop.
    public var recency = PlacedRecency()

    public init(tracker: StageTracker = StageTracker()) {
        self.tracker = tracker
    }

    public struct Output: Sendable, Hashable {
        public var items: [AppGroupItem]
        /// The items of the other Spaces (rule 12), one per key and desktop, before rule 9
        /// merges them. With `items` they say which item stands for a window (rule 29).
        public var elsewhere: [AppGroupItem]
        public var strip: Strip
        /// The snapshot the app items were built from: the given one, without the full-screen
        /// windows when those are items of their own (rule 18). Clicks resolve against it.
        public var itemSnapshot: SystemSnapshot
        /// Rule 11: the fixed order with the keys seen for the first time, when it differs from
        /// `settings.order`; the caller stores it. The strip already uses it. Nil otherwise.
        public var order: [ItemKey]?
    }

    /// Order matters: the active item is stamped before composing so it is large in the same pass.
    /// `statuses` are the resolved app statuses (`StatusBook.resolved()`, rule 19) that fill
    /// the live section (rules 20-22).
    ///
    /// Running it again with an unchanged snapshot (when only a status changed) is safe: no
    /// recency stamp is issued and the remembered stages keep their grouping.
    ///
    /// While the user drags an item (rule 11a) `order` is the order as dragged so far, used in
    /// place of `settings.order` and not reported back, and `dragged` the id of that item.
    public mutating func update(
        snapshot given: SystemSnapshot, settings: SidestageSettings,
        statuses: [AppID: AppStatus] = [:],
        order dragOrder: [ItemKey]? = nil, dragged: String? = nil
    ) -> Output {
        // Rule 9: with one group per desktop a window that follows the user has a home.
        let full = settings.groupByDesktop ? given.homingFollowers() : given
        let stages = tracker.update(with: full)
        // Rule 18: full-screen windows that are items of their own are no app windows.
        let own = settings.showFullScreenWindows
        let snapshot = own ? full.withoutFullScreenWindows() : full
        let items = ItemBuilder.build(stages: stages, snapshot: snapshot)
        recency.retain(apps: Set(full.windows.map(\.appID)))
        // A full-screen window is used while its Space is shown (rule 18).
        let activeKey = snapshot.currentSpaceIsFullScreen
            ? (own ? full.fullScreenWindows.first { $0.spaceID == full.currentSpaceID && !$0.appID.isEmpty } : nil)
                .map { ItemKey($0.appID) }
            : items.first(where: \.isActive)?.key
        recency.observe(active: activeKey.map { PlacedKey(key: $0, space: full.currentSpaceID) })

        let elsewhere = StripComposer.otherSpaceItems(
            snapshot: snapshot, excluding: Set(items.map(\.key)),
            elsewhereStages: tracker.rememberedStagesElsewhere(in: snapshot))
        let fullScreen = own ? full.fullScreenWindows : []
        // Rule 11: a key seen for the first time gets its place now.
        let seen = items.map(\.key) + elsewhere.map(\.key)
            + fullScreen.filter { !$0.appID.isEmpty }.map { ItemKey($0.appID) }
        let order = ItemOrder.merging(
            seen: seen, into: dragOrder ?? settings.order, frontOrder: snapshot.appFrontOrder)

        let strip = StripComposer.compose(
            items: items, elsewhere: elsewhere, snapshot: snapshot,
            order: order, stamps: recency.stamps, settings: settings,
            fullScreenWindows: fullScreen,
            statuses: settings.callsAtTop ? statuses : Self.demotingCalls(statuses),
            trueOrderForGroupOf: dragged)
        return Output(
            items: items, elsewhere: elsewhere, strip: strip, itemSnapshot: snapshot,
            order: dragOrder == nil && order != settings.order ? order : nil)
    }

    /// Rule 25 with `callsAtTop` off: a `call` status asking for the top is placed as `keep`,
    /// whoever set it (the microphone detector, or a helper through the API).
    public static func demotingCalls(_ statuses: [AppID: AppStatus]) -> [AppID: AppStatus] {
        statuses.mapValues { status in
            guard status.state == "call", status.prominence == .top else { return status }
            var kept = status
            kept.prominence = .keep
            return kept
        }
    }
}
