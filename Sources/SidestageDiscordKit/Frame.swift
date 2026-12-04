// Discord's local RPC socket speaks frames: a little-endian uint32 opcode, a little-endian
// uint32 payload length, then that many bytes of JSON (spike S11).

import Foundation

public enum DiscordOpcode: UInt32, Sendable {
    case handshake = 0
    case frame = 1
    case close = 2
    case ping = 3
    case pong = 4
}

public struct DiscordFrame: Equatable, Sendable {
    public var opcode: UInt32
    public var payload: Data

    public init(opcode: UInt32, payload: Data) {
        self.opcode = opcode
        self.payload = payload
    }

    public init(_ opcode: DiscordOpcode, payload: Data) {
        self.init(opcode: opcode.rawValue, payload: payload)
    }

    public var knownOpcode: DiscordOpcode? { DiscordOpcode(rawValue: opcode) }

    /// Header and payload, ready to write to the socket.
    public func encoded() -> Data {
        var data = Data(capacity: 8 + payload.count)
        Self.appendLittleEndian(opcode, to: &data)
        Self.appendLittleEndian(UInt32(payload.count), to: &data)
        data.append(payload)
        return data
    }

    static func appendLittleEndian(_ value: UInt32, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}

/// Collects bytes as they arrive (in pieces of any size) and cuts them into frames.
public struct FrameDecoder: Sendable {
    public enum DecodeError: Error, Equatable {
        case frameTooLarge(UInt32)
    }

    /// Larger payloads are treated as a broken stream.
    public static let maximumPayload: UInt32 = 16 * 1024 * 1024

    private var buffer = Data()

    public init() {}

    /// Bytes received but not yet part of a whole frame.
    public var pendingByteCount: Int { buffer.count }

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    /// The next whole frame, or nil when more bytes are needed.
    public mutating func next() throws -> DiscordFrame? {
        guard buffer.count >= 8 else { return nil }
        let start = buffer.startIndex
        let opcode = Self.readLittleEndian(buffer, at: start)
        let length = Self.readLittleEndian(buffer, at: start + 4)
        guard length <= Self.maximumPayload else { throw DecodeError.frameTooLarge(length) }
        guard buffer.count >= 8 + Int(length) else { return nil }
        let payload = Data(buffer[(start + 8)..<(start + 8 + Int(length))])
        buffer = Data(buffer[(start + 8 + Int(length))...])
        return DiscordFrame(opcode: opcode, payload: payload)
    }

    static func readLittleEndian(_ data: Data, at index: Data.Index) -> UInt32 {
        var value: UInt32 = 0
        for offset in 0..<4 {
            value |= UInt32(data[index + offset]) << (8 * UInt32(offset))
        }
        return value
    }
}
