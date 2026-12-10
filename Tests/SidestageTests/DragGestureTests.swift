import AppKit
import SidestageCore
import SwiftUI
import Testing

@testable import Sidestage

@MainActor private final class RecordingHandler: StripActionHandler {
    var clicks: [String] = []
    var drags: [(id: String, from: CGPoint, to: CGPoint)] = []
    var ends = 0
    func click(itemID: String, anchor: CGRect) { clicks.append(itemID) }
    func setPin(itemID: String, level: PinLevel?) {}
    func drag(itemID: String, from start: CGPoint, to location: CGPoint) { drags.append((itemID, start, location)) }
    func endDrag() { ends += 1 }
    func clickLoose(itemID: String) {}
    func openAccessibilitySettings() {}
    func openSettings() {}
    func quit() {}
    func toggleHidden() {}
    func openBoard() {}
    func toggleAnnouncementsWhileShared() {}
}

/// Rule 11a: the gesture on a real hosted strip, driven by mouse events sent to its window.
@Suite("DragGesture", .serialized)
@MainActor
struct DragGestureTests {
    private func item(_ id: String, live: Bool = false) -> StripItemViewModel {
        StripItemViewModel(
            id: "app:\(id)", key: ItemKey(id), icons: [NSImage(size: NSSize(width: 48, height: 48))],
            appNames: [id], isActive: false, hasMultiWindowLook: false, isLive: live)
    }

    private struct Stage {
        let window: NSWindow
        let state: StripViewState
        let handler: RecordingHandler
    }

    private func stage(items: [StripItemViewModel]) async throws -> Stage {
        let state = StripViewState()
        let handler = RecordingHandler()
        state.handler = handler
        state.items = items
        let host = NSHostingView(rootView: StripRootView(state: state))
        let window = NSPanel(
            contentRect: NSRect(x: -4000, y: -4000, width: 64, height: 400),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        return Stage(window: window, state: state, handler: handler)
    }

    /// A point of the strip's coordinate space (top-left origin) as a window location.
    private func send(_ type: NSEvent.EventType, _ point: CGPoint, to stage: Stage) async throws {
        let height = stage.window.contentView?.bounds.height ?? 0
        let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: point.x, y: height - point.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: stage.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        stage.window.sendEvent(try #require(event))
        try await Task.sleep(for: .milliseconds(30))
    }

    @Test func pressAndReleaseIsAClick() async throws {
        let stage = try await stage(items: [item("a"), item("b")])
        let frame = try #require(stage.state.itemFrames["app:a"])
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        try await send(.leftMouseDown, centre, to: stage)
        try await send(.leftMouseUp, centre, to: stage)
        #expect(stage.handler.clicks == ["app:a"])
        #expect(stage.handler.drags.isEmpty)
        stage.window.close()
    }

    @Test func movingThePointerDragsAndDoesNotClick() async throws {
        let stage = try await stage(items: [item("a"), item("b")])
        let frame = try #require(stage.state.itemFrames["app:a"])
        let start = CGPoint(x: frame.midX, y: frame.midY)
        try await send(.leftMouseDown, start, to: stage)
        for step in 1...6 {
            try await send(.leftMouseDragged, CGPoint(x: start.x, y: start.y + CGFloat(step) * 5), to: stage)
        }
        #expect(stage.handler.drags.first?.id == "app:a")
        #expect(stage.handler.drags.last?.to.y == start.y + 30)
        #expect(stage.handler.drags.allSatisfy { abs($0.from.y - start.y) < 0.5 })
        #expect(stage.handler.ends == 0)
        try await send(.leftMouseUp, CGPoint(x: start.x, y: start.y + 30), to: stage)
        #expect(stage.handler.ends == 1)
        #expect(stage.handler.clicks.isEmpty)
        stage.window.close()
    }

    @Test func aLiveItemIsNotDragged() async throws {
        let stage = try await stage(items: [item("a", live: true), item("b")])
        let frame = try #require(stage.state.itemFrames["app:a"])
        let start = CGPoint(x: frame.midX, y: frame.midY)
        try await send(.leftMouseDown, start, to: stage)
        try await send(.leftMouseDragged, CGPoint(x: start.x, y: start.y + 20), to: stage)
        try await send(.leftMouseUp, CGPoint(x: start.x, y: start.y + 20), to: stage)
        #expect(stage.handler.drags.isEmpty)
        stage.window.close()
    }
}
