// Timestamped lines in ~/Library/Logs/Sidestage/discord-helper.log. Past `maxBytes` the file
// becomes discord-helper.log.1 (replacing an older one) and a new file starts. Never pass
// secrets or tokens.

import Foundation

public final class HelperLog: @unchecked Sendable {
    public let fileURL: URL
    public let maxBytes: Int
    private let lock = NSLock()
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    public init(fileURL: URL, maxBytes: Int = 1_000_000) {
        self.fileURL = fileURL
        self.maxBytes = maxBytes
    }

    public func write(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        let data = Data((formatter.string(from: Date()) + " " + message + "\n").utf8)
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
            try? data.write(to: fileURL)
        }
    }
}
