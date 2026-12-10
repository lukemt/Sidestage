import AppKit
import SidestageCore
import SidestageSystem
import Testing

@testable import Sidestage

private final class FakeCapture: WindowCapturing, @unchecked Sendable {
    var isPermitted = true
    var images: [WindowID: CGImage] = [:]
    var asked: [WindowID] = []
    func image(of windowID: WindowID, fitting pixels: CGSize) async -> CGImage? {
        asked.append(windowID)
        return images[windowID]
    }
    func windowTitles() -> [WindowID: String] { [:] }
}

private func picture() -> CGImage {
    let context = CGContext(
        data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return context.makeImage()!
}

/// Rule 29: the board's measures, its third area and its window images.
@MainActor
@Suite("Board")
struct BoardTests {
    // A tile is 172 x 132; the card keeps 48 from the screen edges and pads its content by 16.

    @Test func aColumnGrowsWideUntilItsBandsAreOneRow() {
        let metrics = BoardMetrics.compute(
            columns: [(shown: 3, hidden: 1)], apps: 0, available: CGSize(width: 1000, height: 800),
            showsPermission: false)
        #expect(metrics.tilesPerRow == [3])
        #expect(metrics.shownRows == 1 && metrics.hiddenRows == 1)
        // Header, a row, the line, a row.
        #expect(metrics.windowsSize == CGSize(width: 516, height: 28 + 132 + 26 + 132))
        #expect(metrics.windowsViewport == metrics.windowsSize)
        // Never narrower than the least width.
        #expect(metrics.contentWidth == 520)
        #expect(metrics.appsViewportHeight == 0)
    }

    @Test func theWidthGoesToTheColumnWithTheMostRows() {
        // Seven tiles fit side by side: the nine and the sixteen windows share them 3 to 4.
        let metrics = BoardMetrics.compute(
            columns: [(shown: 9, hidden: 0), (shown: 16, hidden: 0)], apps: 0,
            available: CGSize(width: 1470, height: 923), showsPermission: false)
        #expect(metrics.tilesPerRow == [3, 4])
        #expect(metrics.shownRows == 4 && metrics.hiddenRows == 0)
        #expect(metrics.windowsSize == CGSize(width: 7 * 172, height: 28 + 4 * 132))
        #expect(metrics.columnWidth(1) == CGFloat(4 * 172))
    }

    @Test func tooManySpacesScrollSideways() {
        let metrics = BoardMetrics.compute(
            columns: Array(repeating: (shown: 1, hidden: 0), count: 10), apps: 0,
            available: CGSize(width: 1000, height: 800), showsPermission: false)
        #expect(metrics.tilesPerRow == Array(repeating: 1, count: 10))
        #expect(metrics.windowsSize.width == 1720)
        #expect(metrics.contentWidth == 872)
        #expect(metrics.windowsViewport.width == 872)
    }

    @Test func tooManyWindowsScrollAndTheThirdAreaShowsThreeRows() {
        let columns = [(shown: 40, hidden: 0)]
        let available = CGSize(width: 700, height: 500)
        let metrics = BoardMetrics.compute(columns: columns, apps: 100, available: available, showsPermission: false)
        #expect(metrics.tilesPerRow == [3])
        #expect(metrics.windowsSize.height == CGFloat(28 + 14 * 132))
        #expect(metrics.appsPerRow == 11)
        #expect(metrics.appsViewportHeight == 150)
        // What is left of 500 after the margins and padding (128), the line (26) and the apps.
        #expect(metrics.windowsViewport.height == 196)
        // The permission notice takes its height from the windows.
        let noticed = BoardMetrics.compute(columns: columns, apps: 100, available: available, showsPermission: true)
        #expect(noticed.windowsViewport.height == 162)
        // A few apps take only the rows they need.
        let few = BoardMetrics.compute(columns: columns, apps: 12, available: available, showsPermission: false)
        #expect(few.appsViewportHeight == 100)
    }

    @Test func theThirdAreaIsEveryAppWithoutAWindowSortedByName() {
        func installed(_ id: AppID, _ name: String) -> InstalledApp {
            InstalledApp(appID: id, name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"))
        }
        let apps = BoardApp.list(
            installed: [installed("i.zed", "Zed"), installed("i.chrome", "Chrome"), installed("i.music", "Music"),
                        installed("i.sidestage", "Sidestage")],
            running: [(id: "i.music", name: "Music"), (id: "i.chrome", name: "Chrome"), (id: "pid:7", name: "alpha")],
            withWindows: ["i.chrome"], own: "i.sidestage")
        #expect(apps.map(\.name) == ["alpha", "Music", "Zed"])
        #expect(apps.map(\.isRunning) == [true, true, false])
    }

    @Test func imagesAreTakenOncePerOpeningAndKeptWhileTheWindowIsThere() async {
        let capture = FakeCapture()
        capture.images = [1: picture(), 3: picture()]
        let store = ThumbnailStore(capture: capture)
        let pixels = CGSize(width: 320, height: 200)
        store.load([1, 2], pixels: pixels)
        await store.task?.value
        #expect(capture.asked == [1, 2])
        #expect(Set(store.images.keys) == [1])

        // A new window while the board is open: only it is asked for.
        store.add([1, 2, 3])
        await store.task?.value
        #expect(capture.asked == [1, 2, 3])
        #expect(Set(store.images.keys) == [1, 3])

        // Window 3 went; window 1 gives no image any more (an overflow stage) and keeps its last.
        capture.images = [:]
        store.stop()
        store.load([1, 2], pixels: pixels)
        await store.task?.value
        #expect(capture.asked == [1, 2, 3, 1, 2])
        #expect(Set(store.images.keys) == [1])
    }

    @Test func withoutThePermissionNothingIsAskedFor() async {
        let capture = FakeCapture()
        capture.isPermitted = false
        let store = ThumbnailStore(capture: capture)
        store.load([1, 2], pixels: CGSize(width: 320, height: 200))
        await store.task?.value
        #expect(capture.asked.isEmpty)
        #expect(store.images.isEmpty)
    }

    @Test func aWindowsTitleIsItsOwnThenTheOneReadWithThePermissionThenTheApp() {
        let state = BoardViewState(thumbnails: ThumbnailStore(capture: FakeCapture()))
        state.titles = [2: "Read later", 1: "ignored"]
        func window(_ id: WindowID, title: String?) -> WindowInfo {
            WindowInfo(id: id, appID: "app", appName: "App", spaceID: 1, order: 0, title: title)
        }
        #expect(state.title(of: window(1, title: "Inbox")) == "Inbox")
        #expect(state.title(of: window(2, title: " ")) == "Read later")
        #expect(state.title(of: window(3, title: nil)) == "App")
    }
}
