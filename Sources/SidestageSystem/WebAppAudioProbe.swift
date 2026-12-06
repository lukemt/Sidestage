// Which window of a browser plays sound (rule 25, spike S13). A Chromium browser plays the
// sound of all its windows and installed web apps (`<browser id>.app.<hash>`) through one audio
// process, so CoreAudio only names the browser. The browser says which window plays in the
// window's accessible title: "<page title> - Audio playing - <app>". This reads that title
// through the accessibility API, also for windows on other Spaces. (The loudspeaker sign in a
// web app's visible title bar is no use: it stays after the sound has stopped.)

import AppKit
import ApplicationServices
import SidestageCore

@MainActor
final class WebAppAudioProbe {
    /// What Chromium puts into the accessible title of a window whose current tab plays sound,
    /// in the browser's language. Only the English one has been seen (spike S13).
    nonisolated static let audibleMarks = [" - Audio playing", "Audiowiedergabe"]
    /// Longest search for the windows of one app; every probe is a round trip to that app.
    static let scanBudget: TimeInterval = 0.1
    /// Apps scanned anew per reading, so a browser with many web apps cannot stall a poll.
    static let scansPerPass = 2

    /// The elements carrying the titles of one app's windows, kept until its set of windows
    /// changes.
    private struct Entry {
        var windowIDs: Set<WindowID>
        var titled: [AXUIElement]
    }

    private var entries: [pid_t: Entry] = [:]
    /// Marked titles seen while no browser played: Chrome leaves the mark on a window that was
    /// paused out of sight (seen on a full-screen web app window). They do not count until
    /// the title changes.
    private var stale: [pid_t: Set<String>] = [:]
    private var lastAsked = Date()
    private var staleIsRead = false
    /// Silence after which a mark is taken as left over (Chrome itself drops it after ~2 s).
    static let staleAfter: TimeInterval = 5

    /// True once per silence, when it has lasted long enough to read the leftover marks.
    var wantsStaleReading: Bool {
        !staleIsRead && Date().timeIntervalSince(lastAsked) >= Self.staleAfter
    }

    /// Remembers the marks that are there although nobody plays. Tried again on the next
    /// reading when not every app could be looked at.
    func readStale(among pids: [pid_t]) {
        guard let marked = markedTitles(among: pids) else { return }
        stale = marked
        staleIsRead = true
    }

    /// The pids among `pids` with a window marked as playing sound; nil while some of them
    /// have not been looked at yet (the next readings get to them). Without the Accessibility
    /// grant the answer is empty.
    func audible(among pids: [pid_t]) -> Set<pid_t>? {
        lastAsked = Date()
        staleIsRead = false
        return markedTitles(among: pids).map { Self.audible(marked: $0, stale: stale) }
    }

    /// The pids with a marked title that is not a leftover. With nothing but leftovers they
    /// count after all: somebody plays, and a video resumed in its window keeps its title.
    nonisolated static func audible(marked: [pid_t: Set<String>], stale: [pid_t: Set<String>]) -> Set<pid_t> {
        let fresh = marked.filter { !$0.value.subtracting(stale[$0.key] ?? []).isEmpty }
        return Set((fresh.isEmpty ? marked : fresh).keys)
    }

    /// Per pid the window titles carrying the mark; nil while some apps are not scanned yet.
    private func markedTitles(among pids: [pid_t]) -> [pid_t: Set<String>]? {
        guard AX.isTrusted, !pids.isEmpty else { return [:] }
        let windows = Self.windowIDsByPID(Set(pids))
        entries = entries.filter { pids.contains($0.key) }
        var scans = 0
        var result: [pid_t: Set<String>] = [:]
        var complete = true
        for pid in pids {
            let ids = windows[pid] ?? []
            if entries[pid]?.windowIDs != ids {
                guard scans < Self.scansPerPass else {
                    complete = false
                    continue
                }
                scans += 1
                entries[pid] = Entry(windowIDs: ids, titled: Self.titledElements(pid: pid, windowIDs: ids))
            }
            let marked = (entries[pid]?.titled ?? [])
                .compactMap { AX.string($0, kAXTitleAttribute as String) }
                .filter(Self.isAudible(title:))
            if !marked.isEmpty { result[pid] = Set(marked) }
        }
        return complete ? result : nil
    }

    nonisolated static func isAudible(title: String) -> Bool {
        audibleMarks.contains { title.contains($0) }
    }

    /// Normal windows (layer 0) of the given pids on every Space.
    private static func windowIDsByPID(_ pids: Set<pid_t>) -> [pid_t: Set<WindowID>] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]
        else { return [:] }
        var result: [pid_t: Set<WindowID>] = [:]
        for window in list {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? WindowID
            else { continue }
            result[pid, default: []].insert(id)
        }
        return result
    }

    /// Per window the element that has its accessible title: the window itself in a browser
    /// window, its first group in a web app window.
    private static func titledElements(pid: pid_t, windowIDs: Set<WindowID>) -> [AXUIElement] {
        var windows = AX.windowsByID(pid: pid).filter { windowIDs.contains($0.key) }
        if windows.count < windowIDs.count {
            // The rest are on other Spaces: found by probing the app's element ids, in one pass.
            let deadline = Date().addingTimeInterval(scanBudget)
            for elementID in UInt64(0)..<3000 where windows.count < windowIDs.count {
                if elementID % 25 == 24, Date() > deadline { break }
                guard let element = PrivateAPI.axElement(pid: pid, elementID: elementID) else { break }
                AXUIElementSetMessagingTimeout(element, AX.messagingTimeout)
                guard let id = PrivateAPI.windowID(of: element), windowIDs.contains(id), windows[id] == nil,
                      AX.string(element, kAXRoleAttribute as String) == (kAXWindowRole as String)
                else { continue }
                windows[id] = element
            }
        }
        return windows.values.compactMap { window in
            ([window] + AX.children(window).prefix(4)).first {
                !(AX.string($0, kAXTitleAttribute as String) ?? "").isEmpty
            }
        }
    }
}
