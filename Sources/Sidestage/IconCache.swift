import AppKit
import SwiftUI
import UniformTypeIdentifiers
import SidestageCore
import SidestageSystem

@MainActor
final class IconCache: IconProviding {
    private let scaleProvider: @MainActor () -> CGFloat
    private var cache: [String: NSImage] = [:]

    init(scaleProvider: @escaping @MainActor () -> CGFloat = { NSScreen.screens.first?.backingScaleFactor ?? 2 }) {
        self.scaleProvider = scaleProvider
    }

    func icon(for appID: AppID, size: CGFloat) -> NSImage {
        let scale = scaleProvider()
        let key = "\(appID)|\(size)|\(scale)"
        if let cached = cache[key] { return cached }
        let image = rasterise(sourceImage(for: appID), size: size, scale: scale)
        cache[key] = image
        return image
    }

    func removeAll() {
        cache.removeAll()
    }

    private func sourceImage(for appID: AppID) -> NSImage {
        if let icon = AppIdentity.runningApplication(for: appID)?.icon { return icon }
        if !appID.hasPrefix(AppIdentity.pidPrefix),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    private func rasterise(_ source: NSImage, size: CGFloat, scale: CGFloat) -> NSImage {
        let pixels = max(1, Int((size * scale).rounded()))
        let fallback = NSImage(size: NSSize(width: size, height: size))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return fallback }
        rep.size = NSSize(width: size, height: size)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return fallback }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(
            in: NSRect(x: 0, y: 0, width: size, height: size),
            from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return image
    }
}
