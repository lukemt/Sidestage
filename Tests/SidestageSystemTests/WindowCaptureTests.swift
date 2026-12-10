import CoreGraphics
import Foundation
import Testing
@testable import SidestageSystem

@Suite("Window capture")
struct WindowCaptureTests {
    @Test func aTransparentImageIsNoImage() throws {
        func image(alpha: CGFloat) throws -> CGImage {
            let context = try #require(CGContext(
                data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: alpha))
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
            return try #require(context.makeImage())
        }
        let box = CGSize(width: 32, height: 32)
        #expect(SystemWindowCapture.fitted(try image(alpha: 0), into: box) == nil)
        // Fitted keeping its proportions, never enlarged.
        let small = try #require(SystemWindowCapture.fitted(try image(alpha: 1), into: box))
        #expect(small.width == 32 && small.height == 20)
        let same = try #require(SystemWindowCapture.fitted(try image(alpha: 1), into: CGSize(width: 500, height: 500)))
        #expect(same.width == 64 && same.height == 40)
    }
}
