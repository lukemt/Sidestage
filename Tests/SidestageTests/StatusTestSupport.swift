import AppKit
import Foundation
import ImageIO
import SidestageCore
import UniformTypeIdentifiers

@testable import Sidestage

/// A clock and scheduler under the test's control: `advance` moves time and runs whatever
/// became due, in order.
@MainActor
final class ManualClock {
    var now = Date(timeIntervalSinceReferenceDate: 10_000)
    private var pending: [(id: Int, due: Date, action: @MainActor () -> Void)] = []
    private var nextID = 0

    var pendingCount: Int { pending.count }

    func schedule(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> (@MainActor () -> Void) {
        nextID += 1
        let id = nextID
        pending.append((id, now.addingTimeInterval(delay), action))
        return { [weak self] in self?.pending.removeAll { $0.id == id } }
    }

    func advance(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
        while let next = pending.filter({ $0.due <= now }).min(by: { $0.due < $1.due }) {
            pending.removeAll { $0.id == next.id }
            next.action()
        }
    }

    func makeCenter() -> StatusCenter {
        StatusCenter(now: { self.now }, schedule: { self.schedule($0, $1) })
    }
}

@MainActor
final class FakeMicrophone: AudioUsageSource {
    private(set) var handler: (@MainActor (AudioUsage) -> Void)?
    private(set) var stops = 0

    func start(_ handler: @escaping @MainActor (AudioUsage) -> Void) {
        self.handler = handler
        handler(AudioUsage())
    }

    func stop() {
        handler = nil
        stops += 1
    }

    func emit(_ apps: Set<AppID>, output: Set<AppID> = []) {
        handler?(AudioUsage(input: apps, output: output))
    }
}

@MainActor
final class FakeScreen: ScreenShareSource {
    private(set) var handler: (@MainActor (Bool) -> Void)?
    private(set) var stops = 0

    func start(_ handler: @escaping @MainActor (Bool) -> Void) {
        self.handler = handler
        handler(false)
    }

    func stop() {
        handler = nil
        stops += 1
    }

    func emit(_ watched: Bool) { handler?(watched) }
}

@MainActor
final class FakePresenter: AnnouncementPresenting {
    var presented: [Announcement] = []
    func present(_ announcement: Announcement) { presented.append(announcement) }
}

enum TestImages {
    /// An image file of `type` (GIF or PNG) with one frame per delay, each 4x4 in one colour.
    static func make(type: UTType, delays: [Double]) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, delays.count, nil)!
        for (index, delay) in delays.enumerated() {
            let properties: [CFString: Any] = type == .gif
                ? [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]]
                : [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]]
            CGImageDestinationAddImage(destination, square(shade: Double(index) / Double(max(1, delays.count))), properties as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    static func square(shade: Double) -> CGImage {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: shade, green: 0.5, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage()!
    }
}

/// Polls `condition` on the main actor for up to `seconds`.
@MainActor
func waitUntil(_ seconds: Double = 3, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() {
        if Date() > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

func temporaryDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
