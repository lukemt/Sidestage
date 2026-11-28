// Append-only diagnostics log at ~/Library/Logs/Sidestage/sidestage.log. Thread-safe; writes
// happen on a private serial queue. When the file exceeds `maxBytes` it is renamed to
// sidestage.log.1 (replacing an older one) and a new file is started.

import Foundation

final class Log: @unchecked Sendable {
    static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Sidestage/sidestage.log")
    }

    /// The app-wide log. `--dump` never writes to it.
    static let shared = Log(fileURL: Log.defaultFileURL)

    let fileURL: URL
    let maxBytes: Int
    private let queue = DispatchQueue(label: "local.sidestage.log")
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    init(fileURL: URL, maxBytes: Int = 1_000_000) {
        self.fileURL = fileURL
        self.maxBytes = maxBytes
    }

    /// Appends one timestamped line (asynchronously).
    func write(_ message: String) {
        let date = Date()
        queue.async { [self] in
            let line = formatter.string(from: date) + " " + message + "\n"
            append(Data(line.utf8))
        }
    }

    /// Blocks until every pending write has reached the file.
    func flush() {
        queue.sync {}
    }

    private func append(_ data: Data) {
        let manager = FileManager.default
        try? manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? manager.attributesOfItem(atPath: fileURL.path))?[.size] as? NSNumber,
           size.intValue + data.count > maxBytes {
            let rotated = fileURL.appendingPathExtension("1")
            try? manager.removeItem(at: rotated)
            try? manager.moveItem(at: fileURL, to: rotated)
        }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
