// Rule 29: the images of the windows on the board.

import CoreGraphics
import Observation
import SidestageCore

/// Holds the last image taken of every window that is still there. Images are taken only on
/// request (while the board is open), one window after the other; a window that gives none
/// keeps the image it had.
@MainActor
@Observable
final class ThumbnailStore {
    private(set) var images: [WindowID: CGImage] = [:]
    @ObservationIgnored private let capture: WindowCapturing
    /// The images being taken (tests await it).
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    /// The windows asked for since the last `load`: `add` does not ask for them again.
    @ObservationIgnored private var requested = Set<WindowID>()
    @ObservationIgnored private var pixels = CGSize.zero

    init(capture: WindowCapturing) {
        self.capture = capture
    }

    /// Takes a fresh image of every window in `windows`, scaled to fit `pixels`, and forgets
    /// the images of all other windows.
    func load(_ windows: [WindowID], pixels: CGSize) {
        self.pixels = pixels
        requested = []
        add(windows)
    }

    /// The windows changed while the board is open: takes the images of the new ones.
    func add(_ windows: [WindowID]) {
        let wanted = Set(windows)
        if images.keys.contains(where: { !wanted.contains($0) }) {
            images = images.filter { wanted.contains($0.key) }
        }
        let new = windows.filter { requested.insert($0).inserted }
        guard !new.isEmpty, capture.isPermitted else { return }
        let earlier = task
        let pixels = pixels
        task = Task { [weak self, capture] in
            await earlier?.value
            for window in new {
                if Task.isCancelled { return }
                guard let image = await capture.image(of: window, fitting: pixels) else { continue }
                guard let self, !Task.isCancelled, self.requested.contains(window) else { return }
                self.images[window] = image
            }
        }
    }

    /// The board closed: nothing more is taken. The images stay for the next time.
    func stop() {
        task?.cancel()
        task = nil
        requested = []
    }
}
