// The Unix socket to the Discord app and a small blocking RPC client on top of it.

import Foundation

public final class DiscordIPCSocket {
    public enum SocketError: Error, Equatable {
        case pathTooLong
        case connect(Int32)
        case io(Int32)
        /// The other side closed the socket.
        case closed
        case decode(FrameDecoder.DecodeError)
    }

    private var descriptor: Int32
    private var decoder = FrameDecoder()

    /// Connects to the socket at `path`.
    public convenience init(path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError.io(errno) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        let bytes = Array(path.utf8)
        guard bytes.count < capacity else {
            Darwin.close(fd)
            throw SocketError.pathTooLong
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let error = errno
            Darwin.close(fd)
            throw SocketError.connect(error)
        }
        self.init(fileDescriptor: fd)
    }

    /// Takes over an open stream socket (tests use one end of a `socketpair`).
    public init(fileDescriptor: Int32) {
        descriptor = fileDescriptor
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit { close() }

    public var isOpen: Bool { descriptor >= 0 }

    public func close() {
        guard descriptor >= 0 else { return }
        Darwin.close(descriptor)
        descriptor = -1
    }

    public func send(_ frame: DiscordFrame) throws {
        guard descriptor >= 0 else { throw SocketError.closed }
        let data = frame.encoded()
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(descriptor, raw.baseAddress! + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw errno == EPIPE ? SocketError.closed : SocketError.io(errno)
                }
                offset += written
            }
        }
    }

    /// The next frame, waiting at most `timeout` seconds; nil when none arrived in time.
    public func receive(timeout: TimeInterval) throws -> DiscordFrame? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            do {
                if let frame = try decoder.next() { return frame }
            } catch let error as FrameDecoder.DecodeError {
                throw SocketError.decode(error)
            }
            guard descriptor >= 0 else { throw SocketError.closed }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(min(remaining * 1000, 60_000).rounded(.up)))
            if ready < 0 {
                if errno == EINTR { continue }
                throw SocketError.io(errno)
            }
            if ready == 0 { continue }
            var buffer = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                throw SocketError.io(errno)
            }
            if count == 0 { throw SocketError.closed }
            decoder.append(Data(buffer[0..<count]))
        }
    }
}

/// Request/answer over the socket. While it waits it answers pings, hands voice events to
/// `onEvent` and calls `idle` at least every half second (which may throw to stop waiting).
public final class DiscordRPCClient {
    public enum ClientError: Error, CustomStringConvertible {
        /// Discord closed the connection (op 2), e.g. code 4000 "Invalid Client ID".
        case closedByDiscord(code: Int?, message: String?)
        case timeout(String)

        public var description: String {
            switch self {
            case .closedByDiscord(let code, let message):
                "Discord closed the connection: \(code.map(String.init) ?? "?") \(message ?? "")"
            case .timeout(let what):
                "no answer to \(what)"
            }
        }
    }

    public let socket: DiscordIPCSocket
    public var onEvent: (RPCMessage) -> Void = { _ in }
    public var idle: () throws -> Void = {}
    /// Makes nonces; tests may replace it.
    public var makeNonce: () -> String = { UUID().uuidString }

    public init(socket: DiscordIPCSocket) {
        self.socket = socket
    }

    /// Sends the handshake and waits for Discord's READY.
    @discardableResult
    public func handshake(clientID: String, timeout: TimeInterval = 10) throws -> RPCMessage {
        try socket.send(DiscordRPC.handshake(clientID: clientID))
        return try wait(for: "handshake", timeout: timeout) { $0.cmd == "DISPATCH" && $0.event == "READY" }
    }

    /// Sends the command built for a fresh nonce and returns the answer with that nonce
    /// (which may be an ERROR answer).
    public func call(
        _ name: String, timeout: TimeInterval = 10, _ build: (String) -> DiscordFrame
    ) throws -> RPCMessage {
        let nonce = makeNonce()
        try socket.send(build(nonce))
        return try wait(for: name, timeout: timeout) { $0.nonce == nonce }
    }

    /// Reads and handles frames for `duration` seconds.
    public func pump(for duration: TimeInterval) throws {
        let deadline = Date().addingTimeInterval(duration)
        while deadline.timeIntervalSinceNow > 0 {
            try idle()
            if let frame = try socket.receive(timeout: min(0.5, max(0, deadline.timeIntervalSinceNow))) {
                if let message = try handle(frame) { dispatch(message) }
            }
        }
    }

    private func wait(
        for what: String, timeout: TimeInterval, matches: (RPCMessage) -> Bool
    ) throws -> RPCMessage {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            try idle()
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { throw ClientError.timeout(what) }
            guard let frame = try socket.receive(timeout: min(0.5, remaining)) else { continue }
            guard let message = try handle(frame) else { continue }
            if matches(message) { return message }
            dispatch(message)
        }
    }

    /// Pings are answered here, a close frame ends the session; op 1 frames are returned.
    private func handle(_ frame: DiscordFrame) throws -> RPCMessage? {
        switch frame.knownOpcode {
        case .ping:
            try socket.send(DiscordFrame(.pong, payload: frame.payload))
            return nil
        case .close:
            let message = RPCMessage(payload: frame.payload)
            throw ClientError.closedByDiscord(code: message?.errorCode, message: message?.errorMessage)
        case .frame:
            return RPCMessage(payload: frame.payload)
        default:
            return nil
        }
    }

    private func dispatch(_ message: RPCMessage) {
        if message.voiceEvent != nil { onEvent(message) }
    }
}
