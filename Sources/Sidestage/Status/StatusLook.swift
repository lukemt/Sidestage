// How a status changes an item's icon (rule 23), resolved into a value the views draw.

import Foundation
import SidestageCore

/// A colour from a status (`#RRGGBB` or a name), or the system accent colour.
struct StatusColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    /// Draw `Color.accentColor` instead of the components.
    var isAccent = false

    static let accent = StatusColor(red: 0, green: 0.48, blue: 1, isAccent: true)
    static let red = StatusColor(red: 1, green: 0.23, blue: 0.19)
    static let orange = StatusColor(red: 1, green: 0.58, blue: 0)
    static let yellow = StatusColor(red: 1, green: 0.8, blue: 0)
    static let green = StatusColor(red: 0.2, green: 0.78, blue: 0.35)
    static let blue = StatusColor(red: 0, green: 0.48, blue: 1)
    static let purple = StatusColor(red: 0.69, green: 0.32, blue: 0.87)
    static let white = StatusColor(red: 1, green: 1, blue: 1)
    static let gray = StatusColor(red: 0.56, green: 0.56, blue: 0.58)
    /// The built-in look of sound: a yellow leaning to green, clear of the orange of a live
    /// microphone. Not a name a status can send.
    static let sound = StatusColor(red: 0.8, green: 0.87, blue: 0.1)

    static let named: [String: StatusColor] = [
        "red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "blue": .blue,
        "purple": .purple, "white": .white, "gray": .gray, "grey": .gray,
    ]

    /// `#RRGGBB` (case-insensitive) or one of `named`; nil for anything else.
    static func parse(_ text: String) -> StatusColor? {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        if let color = named[text] { return color }
        guard text.count == 7, text.hasPrefix("#"),
              let value = UInt32(text.dropFirst(), radix: 16)
        else { return nil }
        return StatusColor(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}

/// What the status layer draws over (or instead of) one app icon.
struct StatusLook: Equatable {
    enum Badge: Equatable {
        case none
        case dot(StatusColor)
        case count(Int)
        /// An SF Symbol on a coloured dot.
        case symbol(String, StatusColor)
    }

    /// Image (possibly animated) from the override folder or the status.
    var image: StatusAnimation?
    var imageMode: StatusImageMode = .over
    var badge: Badge = .none
    var effect: StatusEffect?
    var effectColor: StatusColor = .accent

    /// Nothing to draw.
    var isEmpty: Bool { image == nil && badge == .none && effect == nil }
    /// Needs a running clock: an animation or a pulse.
    var isAnimated: Bool { (image?.frames.count ?? 0) > 1 || effect == .pulse }

    /// The built-in badge of a state (rule 23): `call` is an orange microphone, the
    /// colour macOS marks a microphone in use with (yellow-green and crossed out with the `mic-off` flag: only sound is left, so it is the
    /// colour of `sound`; grey struck-out headphones with `deafened`: nothing is heard
    /// either), `sound` a yellow-green loudspeaker, `attention` a
    /// blue dot or its blue count bubble. Any other state with a
    /// positive `count` shows the count; otherwise no badge.
    static func builtInBadge(for status: AppStatus) -> Badge {
        switch status.state {
        case "call":
            if status.flags.contains("deafened") { return .symbol("headphones.slash", .gray) }
            return status.flags.contains("mic-off")
                ? .symbol("mic.slash.fill", .sound) : .symbol("mic.fill", .orange)
        case "sound":
            return .symbol("speaker.wave.2.fill", .sound)
        case "attention":
            if let count = status.count, count > 0 { return .count(count) }
            return .dot(status.color.flatMap(StatusColor.parse) ?? .blue)
        default:
            if let count = status.count, count > 0 { return .count(count) }
            return .none
        }
    }
}

/// Resolves statuses into looks (rule 23): override file
/// `<overridesRoot>/<appID>/<state>.(png|apng|gif)` → the status's `image` → built-in badge.
@MainActor
final class StatusLookResolver {
    nonisolated static var defaultOverridesRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sidestage/Looks", isDirectory: true)
    }

    static let overrideExtensions = ["png", "apng", "gif"]

    let cache: StatusImageCache
    let overridesRoot: URL
    private let fileExists: (String) -> Bool

    init(
        cache: StatusImageCache? = nil,
        overridesRoot: URL = StatusLookResolver.defaultOverridesRoot,
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.cache = cache ?? StatusImageCache()
        self.overridesRoot = overridesRoot
        self.fileExists = fileExists
    }

    /// The override file for `app` in `state`, if one exists. App ids and states that could
    /// leave the folder (`/`, `..`) have none.
    func overrideFile(app: AppID, state: String) -> URL? {
        func safe(_ part: String) -> Bool {
            !part.isEmpty && !part.contains("/") && !part.contains(":") && part != "." && part != ".."
        }
        guard safe(app), safe(state) else { return nil }
        let folder = overridesRoot.appendingPathComponent(app, isDirectory: true)
        for ext in Self.overrideExtensions {
            let file = folder.appendingPathComponent(state + "." + ext)
            if fileExists(file.path) { return file }
        }
        return nil
    }

    /// The look of `status` for `app`; nil when it changes nothing. While an image is still
    /// loading the look waits for it (no built-in badge flashes up first); an image that failed
    /// falls through to the next source.
    func look(for status: AppStatus, app: AppID) -> StatusLook? {
        var look = StatusLook(imageMode: status.mode, effect: status.effect)
        if status.effect != nil {
            look.effectColor = status.color.flatMap(StatusColor.parse) ?? .accent
        }
        var links: [String] = []
        if let file = overrideFile(app: app, state: status.state) { links.append(file.absoluteString) }
        if let image = status.image, !image.isEmpty { links.append(image) }
        var waiting = false
        search: for link in links {
            switch cache.entry(for: link) {
            case .loaded(let animation):
                look.image = animation
                break search
            case .loading:
                waiting = true
                break search
            case .failed:
                continue
            }
        }
        if look.image == nil && !waiting {
            look.badge = StatusLook.builtInBadge(for: status)
            // A call lights its whole tile: orange and breathing while the microphone is live,
            // steady yellow-green while muted (like `sound`), steady white while deafened. An effect sent with the
            // status wins.
            if status.state == "call", status.effect == nil {
                let deafened = status.flags.contains("deafened")
                let live = !status.flags.contains("mic-off") && !deafened
                look.effect = live ? .pulse : .glow
                look.effectColor = deafened ? .white : live ? .orange : .sound
            }
            // An app playing sound: steady yellow-green.
            if status.state == "sound", status.effect == nil {
                look.effect = .glow
                look.effectColor = .sound
            }
        } else if look.image != nil, let count = status.count, count > 0 {
            look.badge = .count(count)
        }
        return look.isEmpty ? nil : look
    }
}
