// Images for status looks (rule 23): fetched once per link, decoded into frames with their
// delays (PNG, APNG, GIF), kept in memory. Failures are remembered for a while so a status
// refreshed every few seconds does not refetch a broken link each time.

import CoreGraphics
import Foundation
import ImageIO
import SidestageCore

/// The decoded frames of one status image. A still image has one frame.
struct StatusAnimation: Equatable, @unchecked Sendable {
    /// The link the frames came from; identifies them.
    let key: String
    let frames: [CGImage]
    /// Seconds per frame, same count as `frames`, each at least `StatusImageCache.minimumDelay`.
    let delays: [Double]

    var duration: Double { delays.reduce(0, +) }

    /// The frame to show `time` seconds into a loop of the animation.
    func frameIndex(at time: Double) -> Int {
        guard frames.count > 1, duration > 0 else { return 0 }
        var t = time.truncatingRemainder(dividingBy: duration)
        if t < 0 { t += duration }
        for (index, delay) in delays.enumerated() {
            if t < delay { return index }
            t -= delay
        }
        return frames.count - 1
    }

    static func == (lhs: StatusAnimation, rhs: StatusAnimation) -> Bool {
        lhs.key == rhs.key && lhs.delays == rhs.delays && lhs.frames.count == rhs.frames.count
    }
}

@MainActor
final class StatusImageCache {
    /// Fetches the bytes behind a link. Must refuse more than `maxBytes`.
    typealias Loader = @Sendable (_ url: URL, _ maxBytes: Int) async throws -> Data

    enum Entry: Equatable {
        case loading
        case loaded(StatusAnimation)
        /// Will be retried from this moment on.
        case failed(retryAfter: Date)
    }

    enum LoadError: Error, Equatable {
        case unsupportedScheme
        case tooLarge
        case httpStatus(Int)
        case undecodable
    }

    nonisolated static let maxBytes = 5 * 1024 * 1024
    nonisolated static let defaultDelay = 0.1
    nonisolated static let minimumDelay = 0.02
    /// Frames are scaled down to this edge length; more is never drawn.
    nonisolated static let maxPixelSize = 256
    nonisolated static let maxFrames = 120
    nonisolated static let failureRetry: TimeInterval = 60
    /// Links remembered at most; beyond that the oldest finished entries are dropped.
    nonisolated static let maxEntries = 32

    /// Called on the main actor after an image finished loading (or failed).
    var onLoad: (() -> Void)?

    private let loader: Loader
    private let now: () -> Date
    private let log: Log?
    private var entries: [String: Entry] = [:]
    private var order: [String] = []

    init(loader: @escaping Loader = StatusImageCache.defaultLoader, now: @escaping () -> Date = Date.init, log: Log? = nil) {
        self.loader = loader
        self.now = now
        self.log = log
    }

    /// The frames for `link` when loaded; nil while loading or after a failure. The first call
    /// for a link starts loading it.
    func image(for link: String) -> StatusAnimation? {
        if case .loaded(let animation) = entry(for: link) { return animation }
        return nil
    }

    /// The state of `link`, starting a load when it is unknown or its failure has expired.
    func entry(for link: String) -> Entry {
        if let entry = entries[link] {
            guard case .failed(let retryAfter) = entry, now() >= retryAfter else { return entry }
        }
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme)
        else {
            store(.failed(retryAfter: now().addingTimeInterval(Self.failureRetry)), for: link)
            return entries[link]!
        }
        store(.loading, for: link)
        let loader = self.loader
        Task { @MainActor [weak self] in
            let result: Result<StatusAnimation, Error>
            do {
                let data = try await loader(url, Self.maxBytes)
                guard data.count <= Self.maxBytes else { throw LoadError.tooLarge }
                let decoded = await Task.detached { Self.decode(data, key: link) }.value
                guard let decoded else { throw LoadError.undecodable }
                result = .success(decoded)
            } catch {
                result = .failure(error)
            }
            self?.finished(link, result)
        }
        return .loading
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
    }

    private func finished(_ link: String, _ result: Result<StatusAnimation, Error>) {
        // Dropped meanwhile (removeAll, eviction): nothing to report.
        guard entries[link] == .loading else { return }
        switch result {
        case .success(let animation):
            log?.write("STATUS image loaded link=\(link) frames=\(animation.frames.count)")
            store(.loaded(animation), for: link)
        case .failure(let error):
            let reason = error is LoadError ? "\(error)" : error.localizedDescription
            log?.write("STATUS image failed link=\(link) error=\(reason.replacingOccurrences(of: "\n", with: " "))")
            store(.failed(retryAfter: now().addingTimeInterval(Self.failureRetry)), for: link)
        }
        onLoad?()
    }

    private func store(_ entry: Entry, for link: String) {
        if entries[link] == nil { order.append(link) }
        entries[link] = entry
        while order.count > Self.maxEntries,
              let victim = order.first(where: { entries[$0] != .loading }) {
            entries[victim] = nil
            order.removeAll { $0 == victim }
        }
    }

    // MARK: Decoding

    /// All frames of a PNG, APNG or GIF (or any single image ImageIO reads), scaled down to
    /// `maxPixelSize`, with the per-frame delays. Nil when nothing decodes.
    nonisolated static func decode(_ data: Data, key: String) -> StatusAnimation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = min(CGImageSourceGetCount(source), maxFrames)
        guard count > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        var frames: [CGImage] = []
        var delays: [Double] = []
        for index in 0..<count {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
            else { continue }
            frames.append(image)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            delays.append(frameDelay(properties ?? [:]))
        }
        guard !frames.isEmpty else { return nil }
        return StatusAnimation(key: key, frames: frames, delays: delays)
    }

    /// The delay of one frame: the unclamped value when present, else the clamped one, from the
    /// APNG or GIF dictionary; `defaultDelay` when there is none, never below `minimumDelay`.
    nonisolated static func frameDelay(_ properties: [CFString: Any]) -> Double {
        func number(_ dictionary: CFString, _ keys: [CFString]) -> Double? {
            guard let inner = properties[dictionary] as? [CFString: Any] else { return nil }
            for key in keys {
                if let value = (inner[key] as? NSNumber)?.doubleValue, value > 0 { return value }
            }
            return nil
        }
        let delay = number(
            kCGImagePropertyPNGDictionary,
            [kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime])
            ?? number(
                kCGImagePropertyGIFDictionary,
                [kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime])
            ?? defaultDelay
        return max(delay, minimumDelay)
    }

    // MARK: Loading

    /// Files are read from disk, http(s) links fetched with a 10 s timeout; more than
    /// `maxBytes` is refused without reading it all.
    nonisolated static let defaultLoader: Loader = { url, maxBytes in
        switch url.scheme?.lowercased() {
        case "file":
            let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            guard size <= maxBytes else { throw LoadError.tooLarge }
            return try Data(contentsOf: url)
        case "http", "https":
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue("Sidestage", forHTTPHeaderField: "User-Agent")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            configuration.timeoutIntervalForResource = 10
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }
            let (bytes, response) = try await session.bytes(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw LoadError.httpStatus(http.statusCode)
            }
            if response.expectedContentLength > Int64(maxBytes) { throw LoadError.tooLarge }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { throw LoadError.tooLarge }
            }
            return data
        default:
            throw LoadError.unsupportedScheme
        }
    }
}
