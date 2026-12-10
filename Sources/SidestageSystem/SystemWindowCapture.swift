// Rule 29: images of windows for the board (spike S18).

import AppKit
import SidestageCore

/// The Screen Recording permission, which window images and the titles of windows on other
/// Spaces need.
public enum ScreenRecordingPermission {
    public static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system's prompt the first time it is called; later the system shows nothing,
    /// so System Settings is opened instead. macOS applies a new grant at the next launch.
    public static func request() {
        if !CGRequestScreenCaptureAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Takes the image of one window at a time, off the main thread.
public final class SystemWindowCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "sidestage.window-capture", qos: .userInitiated)

    public init() {}

    public var isPermitted: Bool { ScreenRecordingPermission.isGranted }

    /// The image of the window, scaled down to fit `pixels` (never up). Nil when the window
    /// server has none: a window of a stage Stage Manager does not show, a window that has
    /// gone, or no permission.
    public func image(of windowID: WindowID, fitting pixels: CGSize) async -> CGImage? {
        await withCheckedContinuation { continuation in
            queue.async {
                let image = PrivateAPI.windowImage(windowID).flatMap { Self.fitted($0, into: pixels) }
                continuation.resume(returning: image)
            }
        }
    }

    /// Titles of the windows of every Space, by window id; empty without the permission.
    public func windowTitles() -> [WindowID: String] {
        guard isPermitted,
              let entries = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]]
        else { return [:] }
        var titles: [WindowID: String] = [:]
        for entry in entries {
            guard let id = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let title = entry[kCGWindowName as String] as? String, !title.isEmpty
            else { continue }
            titles[id] = title
        }
        return titles
    }

    /// `image` drawn to fit `pixels`, keeping its proportions; nil when it has nothing in it.
    static func fitted(_ image: CGImage, into pixels: CGSize) -> CGImage? {
        guard image.width > 0, image.height > 0, !isTransparent(image) else { return nil }
        let scale = min(1, pixels.width / CGFloat(image.width), pixels.height / CGFloat(image.height))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = bitmap(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Nothing but clear pixels: reduced to 8 x 8, where every pixel averages its part.
    static func isTransparent(_ image: CGImage) -> Bool {
        guard let context = bitmap(width: 8, height: 8), let data = context.data else { return false }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return stride(from: 3, to: 8 * context.bytesPerRow, by: 4).allSatisfy { bytes[$0] == 0 }
    }

    private static func bitmap(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
