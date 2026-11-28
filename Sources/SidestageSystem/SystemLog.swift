// Diagnostics hook of the system layer. The app installs a handler that writes to its log
// file; without a handler messages are dropped. Never prints to stdout (--dump owns stdout).

import Foundation

public enum SystemLog {
    /// Receives one line per message. Set once at app launch, before services are created.
    nonisolated(unsafe) public static var handler: (@Sendable (String) -> Void)?

    public static func log(_ message: @autoclosure () -> String) {
        guard let handler else { return }
        handler(message())
    }
}
