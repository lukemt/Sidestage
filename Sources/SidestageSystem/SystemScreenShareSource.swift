// Rule 28: whether something records or shares the screen. Spike S16: the window server's
// `SLSIsScreenWatcherPresent` follows a capture stream within a fraction of a second and ignores
// screenshots; nothing names the capturing app.

import Foundation
import SidestageCore

@MainActor
public final class SystemScreenShareSource: ScreenShareSource {
    /// Whether the screen is watched right now.
    public typealias Reader = @MainActor () -> Bool

    private let pollInterval: TimeInterval
    private let reader: Reader
    private var handler: (@MainActor (Bool) -> Void)?
    private var timer: DispatchSourceTimer?
    private var last: Bool?

    public init(
        pollInterval: TimeInterval = 1.0,
        reader: @escaping Reader = { PrivateAPI.isScreenWatched() ?? false }
    ) {
        self.pollInterval = pollInterval
        self.reader = reader
    }

    public func start(_ handler: @escaping @MainActor (Bool) -> Void) {
        stop()
        self.handler = handler
        poll()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(100))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.poll() }
        }
        source.resume()
        timer = source
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        handler = nil
        last = nil
    }

    /// Reads once and reports a change. The timer calls it; tests call it directly.
    public func poll() {
        let watched = reader()
        guard watched != last else { return }
        last = watched
        handler?(watched)
    }
}
