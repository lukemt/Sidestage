// The contract between the strip views (SwiftUI) and the app model. Views read only these
// types and report user intent through `StripActionHandler`; they never touch system code.

import AppKit
import Observation
import SidestageCore
import SwiftUI

/// How the views read the strip's screen edge.
extension StripEdge {
    /// Where the strip lies in its panel: against the screen edge.
    var alignment: Alignment {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    /// The edge the strip slides out of and back into.
    var moveEdge: Edge {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    var unitPoint: UnitPoint {
        switch self {
        case .left: .leading
        case .right: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    /// One point toward the screen edge, in view coordinates (y grows downward).
    var outward: CGSize {
        switch self {
        case .left: CGSize(width: -1, height: 0)
        case .right: CGSize(width: 1, height: 0)
        case .top: CGSize(width: 0, height: -1)
        case .bottom: CGSize(width: 0, height: 1)
        }
    }

    /// The chevron pointing at the screen edge, or away from it.
    func chevron(outward: Bool) -> String {
        switch self {
        case .left: outward ? "chevron.left" : "chevron.right"
        case .right: outward ? "chevron.right" : "chevron.left"
        case .top: outward ? "chevron.up" : "chevron.down"
        case .bottom: outward ? "chevron.down" : "chevron.up"
        }
    }
}

extension View {
    /// A frame given along the strip and across it: height and width in a column (`vertical`),
    /// width and height in a row.
    func frame(along: CGFloat? = nil, across: CGFloat? = nil, vertical: Bool) -> some View {
        frame(width: vertical ? across : along, height: vertical ? along : across)
    }
}

/// Layout constants shared by the views and the panel controller.
///
/// The names speak of the column the strip is at the left or right edge: a "width" runs across
/// the strip, a "height" along it. At the top or bottom edge the strip is a row and the two
/// change places (`frame(along:across:vertical:)`).
enum StripLayout {
    /// Name of the coordinate space attached to the outermost strip view. Its origin is the
    /// top-left of the hosting view (NSHostingView is flipped), so rects in it can be passed
    /// straight to `NSMenu.popUp(positioning:at:in:)` with the hosting view.
    static let coordinateSpaceName = "sidestage.strip"
    /// Distance of the panel from its screen edge, in points.
    static let screenEdgeInset: CGFloat = 4
    /// Horizontal space around the icon column; the panel width is `iconSize + horizontalChrome`.
    static let horizontalChrome: CGFloat = 16
    /// Padding inside a section's background before its first row and after its last.
    static let contentPadding: CGFloat = 6
    /// Rule 10a: the visible distance between the backgrounds of two sections, and from the
    /// strip to the loose items.
    static let sectionGap: CGFloat = 8
    /// Corner radius of a section's background.
    static let backgroundCornerRadius: CGFloat = 14
    /// Valid icon size range (settings slider).
    static let iconSizeRange: ClosedRange<Double> = 32...64
    /// Room the active highlight needs around the icon, in total (both sides together).
    static let highlightMargin: CGFloat = 8

    /// Height of one item cell. The cell carries up to `highlightMargin` of the icon gap; the
    /// active item always has the full margin, so with a small gap its neighbours make room.
    static func cellHeight(iconSize: Double, iconGap: Double, isActive: Bool) -> CGFloat {
        CGFloat(iconSize) + (isActive ? highlightMargin : min(CGFloat(iconGap), highlightMargin))
    }

    /// Column spacing between cells: the part of the icon gap the cells do not carry.
    static func cellSpacing(iconGap: Double) -> CGFloat {
        max(CGFloat(iconGap) - highlightMargin, 0)
    }

    /// Edge length of a loose-window tile.
    static func looseTileSide(iconSize: Double) -> CGFloat { (CGFloat(iconSize) * 0.8).rounded() }
    /// Smallest distance between the strip and the loose items, and between two of them
    /// (their glow needs it). Otherwise the section gap and the icon gap apply.
    static let looseMinGap: CGFloat = 4

    /// Rule 9a: edge length of a small item's icon; two of them, with a little room between,
    /// fill one icon width.
    static func smallIconSide(iconSize: Double) -> Double { (iconSize / 2 - 2).rounded() }
    /// Rule 9a: width of a small item's cell: half the icon column.
    static func smallCellWidth(iconSize: Double) -> CGFloat { CGFloat(iconSize) / 2 }

    /// Exact panel width for an icon size.
    static func panelWidth(iconSize: Double) -> CGFloat {
        CGFloat(iconSize) + horizontalChrome
    }
}

/// Rule 10a: the sections of the strip, each on a background of its own. The ids are stable,
/// so a background keeps its identity while its rows change.
enum StripSection {
    static let warning = "warning"
    static let live = "live"
    /// The one list for all desktops (rule 9, not grouped).
    static let list = "list"
    static let handle = "handle"
    /// The group of one Space (rule 9, grouped).
    static func space(_ id: SpaceID) -> String { "space.\(id)" }
}

/// One strip item as the views draw it.
struct StripItemViewModel: Identifiable, Equatable {
    /// `StripItem.id` ("app:" + item key); stable across refreshes, used for animation.
    let id: String
    let key: ItemKey
    /// App icons, most recent app first (first is drawn on top). Never empty. Already
    /// rasterised at the strip's icon size and display scale; draw them, do not resize upward.
    let icons: [NSImage]
    /// App names in the same order as `icons` (tooltip / accessibility label).
    let appNames: [String]
    /// Contains the active stage: draw the unmistakable active highlight.
    let isActive: Bool
    /// Rule 6: draw the "stack" treatment.
    let hasMultiWindowLook: Bool
    /// Rule 11: what the key is pinned to, if it is (the context menu's two toggles).
    var pin: PinLevel? = nil
    /// Set when every window of the item is on another Space: the desktop number, or a
    /// full-screen glyph. The item is drawn dimmed with this badge; a click goes there.
    var elsewhereBadge: String? = nil
    /// Rule 10a: the section the item stands in, a `StripSection` id.
    var section: String = StripSection.list
    /// Layers of the multi-window pile: 2 for exactly two windows, else 3.
    var pileLayers: Int = 3
    /// Rule 18: set (possibly empty) for a full-screen window item — the window title. Such an
    /// item is drawn as an icon on a small screen and cannot be pinned.
    var fullScreenTitle: String? = nil
    /// Rule 20: in the live section; cannot be pinned or unpinned meanwhile.
    var isLive: Bool = false
    /// Rule 22: a status item (an app without windows); drawn as its plain icon.
    var isStatusItem: Bool = false
    /// Rule 23: the status look of each app, in the same order as `icons`; empty or nil where
    /// an app has no status (or one that changes nothing).
    var looks: [StatusLook?] = []
    /// Rule 9a: drawn as a half-size icon, two per line.
    var isSmall: Bool = false

    /// Rule 11a: an app item below the live section can be dragged to another place.
    var isDraggable: Bool { !isLive && !isStatusItem && fullScreenTitle == nil }

    /// The look of the app at `index`, if any.
    func look(at index: Int) -> StatusLook? {
        looks.indices.contains(index) ? looks[index] : nil
    }
}

/// A loose window item (rule 17): a ghost tile outside the strip proper.
struct LooseItemViewModel: Identifiable, Equatable {
    /// `LooseWindowItem.id` ("loose:" + app id).
    let id: String
    let icon: NSImage
    let appName: String
    let windowCount: Int
}

/// User intents raised by the strip views. Implemented by the app model.
@MainActor
protocol StripActionHandler: AnyObject {
    /// Primary click on an item. `anchor` is the item's frame in `StripLayout.coordinateSpaceName`.
    func click(itemID: String, anchor: CGRect)
    /// Rule 11: pin the item's key at `level`, or unpin it with nil.
    func setPin(itemID: String, level: PinLevel?)
    /// Rule 11a: the pointer drags an item; both points are in `StripLayout.coordinateSpaceName`,
    /// `start` where the drag began. Called for every pointer move.
    func drag(itemID: String, from start: CGPoint, to location: CGPoint)
    /// Rule 11a: the drag ended or was cancelled.
    func endDrag()
    /// Click on a loose window item (rule 17).
    func clickLoose(itemID: String)
    /// Click on the Accessibility warning item.
    func openAccessibilitySettings()
    func openSettings()
    func quit()
    /// The strip's hide handle: hide the strip on the current Space, or show it there (rule 13a).
    func toggleHidden()
    /// The strip's board button: open the board, or close it (rule 29).
    func openBoard()
    /// Rule 28a: show announcements for the rest of this screen share, or marks only again.
    func toggleAnnouncementsWhileShared()
}

/// Everything the strip views display. Owned and mutated by the app model on the main actor.
@MainActor
@Observable
final class StripViewState {
    /// Rule 20: the live section, above the groups.
    var live: [StripItemViewModel] = []
    /// Rule 9: the groups, one after the other, in the order they are drawn.
    var items: [StripItemViewModel] = []
    /// Icon edge length in points (settings.iconSize, clamped to `StripLayout.iconSizeRange`).
    var iconSize: Double = SidestageSettings.defaultIconSize
    var background: StripBackground = .glass
    /// Rule 28: something records or shares the screen; the background is tinted.
    var isScreenShared = false
    /// Rule 28a: announcements are shown during this share; the strip menu's toggle.
    var announcementsAllowedWhileShared = false
    /// Distance in points between the icon squares of neighbouring items (0 = touching).
    var itemSpacing: Double = SidestageSettings.defaultItemSpacing
    /// Rule 10a: the section of the Space being shown, drawn tinted; nil in the one list for
    /// all desktops. No section has this id while that Space has no item.
    var currentSection: String?
    /// Opacity of items whose windows are all on other Spaces.
    var otherSpaceOpacity: Double = SidestageSettings.defaultOtherSpaceOpacity
    /// Draw the desktop-number badge on items from other Spaces.
    var showsSpaceNumbers: Bool = false
    /// Loose window items, drawn before or after the strip (above or below a column, left or
    /// right of a row) without moving it.
    var loose: [LooseItemViewModel] = []
    var looseAtTop: Bool = true
    /// Show the small Accessibility warning item at the top of the strip.
    var showsPermissionWarning: Bool = false
    /// The screen edge the strip sits on.
    var edge: StripEdge = .left
    /// Rule 13a: the strip is hidden on this Space and not out: at most the tab is drawn.
    var isCollapsed: Bool = false
    /// Rule 13a: a hidden strip is out because the pointer is at its edge; its handle then
    /// keeps it shown.
    var isPeeking: Bool = false
    /// Rule 13a: a hidden strip leaves a tab at the edge (not on a full-screen Space).
    var showsEdgeTab: Bool = true

    /// Rule 11a: the item being dragged. It is drawn as a gap; a copy follows the pointer.
    var draggedID: String?
    /// Rule 11a: the dragged item's frame when it was lifted, and how far the pointer has
    /// moved since. Read by the drag overlay only, so a pointer move redraws nothing else.
    var dragOrigin: CGRect = .zero
    var dragTranslation: CGSize = .zero

    @ObservationIgnored weak var handler: StripActionHandler?
    /// Frame of every drawn strip item by id, in `StripLayout.coordinateSpaceName` (top-left
    /// origin of the hosting view). Written by the views as they lay out; never observed, so
    /// writing it causes no update. Target of the announcement fly-in (rule 24).
    @ObservationIgnored var itemFrames: [String: CGRect] = [:]

    init() {}

    /// The strip proper has nothing to draw (no pill then).
    var stripIsEmpty: Bool {
        live.isEmpty && items.isEmpty && !showsPermissionWarning
    }
    /// Nothing to draw at all.
    var isEmpty: Bool { stripIsEmpty && loose.isEmpty }
}
