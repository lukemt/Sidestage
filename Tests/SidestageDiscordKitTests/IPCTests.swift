import Foundation
import Testing

@testable import SidestageDiscordKit

/// A fake Discord on the other end of a socket pair, run by a script on a background thread.
private final class FakeDiscord: @unchecked Sendable {
    let server: DiscordIPCSocket
    let client: DiscordIPCSocket
    private let lock = NSLock()
    private var _received: [DiscordFrame] = []

    init() {
        var fds: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        server = DiscordIPCSocket(fileDescriptor: fds[0])
        client = DiscordIPCSocket(fileDescriptor: fds[1])
    }

    var received: [DiscordFrame] {
        lock.lock()
        defer { lock.unlock() }
        return _received
    }

    /// Reads one frame from the client.
    func read() throws -> DiscordFrame {
        guard let frame = try server.receive(timeout: 5) else { throw DiscordRPCClient.ClientError.timeout("fake") }
        lock.lock()
        _received.append(frame)
        lock.unlock()
        return frame
    }

    func send(_ op: DiscordOpcode, _ text: String) throws {
        try server.send(DiscordFrame(op, payload: Data(text.utf8)))
    }

    func run(_ script: @escaping @Sendable (FakeDiscord) throws -> Void) {
        Thread.detachNewThread { try? script(self) }
    }
}

private func nonce(of frame: DiscordFrame) -> String {
    ((try? JSONSerialization.jsonObject(with: frame.payload)) as? [String: Any])?["nonce"] as? String ?? ""
}

@Suite("IPC client")
struct IPCTests {
    @Test func handshakePingsEventsAndAnswers() throws {
        let fake = FakeDiscord()
        fake.run { fake in
            _ = try fake.read()  // handshake
            try fake.send(.ping, "p1")
            try fake.send(.frame, #"{"cmd":"DISPATCH","evt":"READY","data":{"v":1}}"#)
            var command = try fake.read()
            while command.opcode != 1 { command = try fake.read() }  // the pong comes first
            // An event and an unrelated answer arrive before the answer.
            try fake.send(.frame, #"{"cmd":"DISPATCH","evt":"VOICE_SETTINGS_UPDATE","data":{"mute":true,"deaf":false}}"#)
            try fake.send(.frame, #"{"cmd":"GET_VOICE_SETTINGS","data":{},"nonce":"other"}"#)
            try fake.send(.frame, #"{"cmd":"GET_VOICE_SETTINGS","data":{"mute":true,"deaf":false},"nonce":"\#(nonce(of: command))"}"#)
            try fake.send(.frame, #"{"cmd":"DISPATCH","evt":"VOICE_CHANNEL_SELECT","data":{"channel_id":"5"}}"#)
            try fake.send(.close, #"{"code":1000,"message":"bye"}"#)
        }
        let client = DiscordRPCClient(socket: fake.client)
        var events: [VoiceEvent] = []
        var idleCalls = 0
        client.onEvent = { if let event = $0.voiceEvent { events.append(event) } }
        client.idle = { idleCalls += 1 }

        let ready = try client.handshake(clientID: "123")
        #expect(ready.event == "READY")
        let answer = try client.call("GET_VOICE_SETTINGS") { DiscordRPC.command("GET_VOICE_SETTINGS", nonce: $0) }
        #expect(VoiceEvent.fromVoiceSettings(answer) == .settings(mute: true, deaf: false))
        #expect(events == [.settings(mute: true, deaf: false)])

        #expect {
            try client.pump(for: 5)
        } throws: { error in
            guard case DiscordRPCClient.ClientError.closedByDiscord(let code, let message) = error else { return false }
            return code == 1000 && message == "bye"
        }
        #expect(events == [.settings(mute: true, deaf: false), .channel(id: "5")])
        #expect(idleCalls > 0)

        // The handshake, the pong with the ping's payload, the command.
        let frames = fake.received
        #expect(frames.map(\.opcode) == [0, 4, 1])
        #expect(frames[1].payload == Data("p1".utf8))
    }

    @Test func invalidClientIDClosesTheHandshake() {
        let fake = FakeDiscord()
        fake.run { fake in
            _ = try fake.read()
            try fake.send(.close, #"{"code":4000,"message":"Invalid Client ID"}"#)
        }
        let client = DiscordRPCClient(socket: fake.client)
        #expect {
            try client.handshake(clientID: "0")
        } throws: { error in
            guard case DiscordRPCClient.ClientError.closedByDiscord(let code, _) = error else { return false }
            return code == 4000
        }
    }

    @Test func aClosedSocketAndAnIdleThatStops() {
        struct Stop: Error {}
        let fake = FakeDiscord()
        let client = DiscordRPCClient(socket: fake.client)
        client.idle = { throw Stop() }
        #expect(throws: Stop.self) { try client.pump(for: 1) }

        client.idle = {}
        fake.server.close()
        #expect(throws: DiscordIPCSocket.SocketError.closed) { try client.pump(for: 1) }
    }

    @Test func connectingToNothingFails() {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString)").path
        #expect {
            _ = try DiscordIPCSocket(path: path)
        } throws: { error in
            if case DiscordIPCSocket.SocketError.connect = error { return true }
            return false
        }
    }
}
