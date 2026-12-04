// Minimal HTTP/1.1 server for the local status API (wire format v1). Listens on 127.0.0.1 only,
// one request per connection, Content-Length bodies only (no chunked encoding, no keep-alive,
// no TLS). Authentication, CORS and routing belong to the app's router; every method, OPTIONS
// included, is handed to the handler. Parsing and serialisation are pure static functions.

import Foundation
import Network

// MARK: - Request and response

public struct HTTPRequest: Sendable, Equatable {
    /// Request method as sent ("GET", "PUT", "OPTIONS", ...).
    public var method: String
    /// Percent-decoded path without the query ("/v1/apps/com.example/status").
    public var path: String
    /// Path split at "/" with each segment percent-decoded separately, empty segments dropped,
    /// so an encoded "%2F" stays inside its segment.
    public var pathSegments: [String]
    /// Raw query string after "?" (still percent-encoded), nil when the target has no "?".
    public var query: String?
    /// Header fields keyed by lowercased name; repeated fields are joined with ", ".
    public var headers: [String: String]
    public var body: Data

    public init(
        method: String, path: String, pathSegments: [String]? = nil, query: String? = nil,
        headers: [String: String] = [:], body: Data = Data()
    ) {
        self.method = method
        self.path = path
        self.pathSegments = pathSegments ?? path.split(separator: "/").map(String.init)
        self.query = query
        var lowered: [String: String] = [:]
        for (name, value) in headers { lowered[name.lowercased()] = value }
        self.headers = lowered
        self.body = body
    }

    /// Header value by case-insensitive name.
    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    /// Decoded query parameters ("+" means space); the first occurrence of a name wins.
    public var queryParameters: [String: String] {
        guard let query, !query.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = Self.decodeQueryComponent(parts[0])
            let value = parts.count > 1 ? Self.decodeQueryComponent(parts[1]) : ""
            guard let name, let value, result[name] == nil else { continue }
            result[name] = value
        }
        return result
    }

    private static func decodeQueryComponent(_ raw: Substring) -> String? {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    /// Extra header fields. `Content-Length` and `Connection` are always set by serialisation.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// No body (204 by default).
    public static func empty(status: Int = 204, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: status, headers: headers)
    }

    /// Already-encoded JSON.
    public static func json(_ data: Data, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
        var all = headers
        all["Content-Type"] = "application/json; charset=utf-8"
        return HTTPResponse(status: status, headers: all, body: data)
    }

    /// Encodes `value` as JSON; an encoding failure becomes a 500 error response.
    public static func json<T: Encodable>(
        _ value: T, status: Int = 200, headers: [String: String] = [:],
        encoder: JSONEncoder = JSONEncoder()
    ) -> HTTPResponse {
        do {
            return json(try encoder.encode(value), status: status, headers: headers)
        } catch {
            return self.error(500, "response encoding failed")
        }
    }

    /// `{"error": message}` with the given status.
    public static func error(_ status: Int, _ message: String, headers: [String: String] = [:]) -> HTTPResponse {
        let data = (try? JSONEncoder().encode(["error": message])) ?? Data("{}".utf8)
        return json(data, status: status, headers: headers)
    }

    /// The full response on the wire: status line, headers sorted by name, then
    /// `Content-Length` and `Connection: close`. CR, LF and NUL are stripped from header names
    /// and values so a header can never split the response.
    public func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(for: status))\r\n"
        let reserved: Set<String> = ["content-length", "connection", "transfer-encoding"]
        for (name, value) in headers.sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
            let cleanName = Self.sanitize(name)
            guard !cleanName.isEmpty, !reserved.contains(cleanName.lowercased()) else { continue }
            head += "\(cleanName): \(Self.sanitize(value))\r\n"
        }
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private static func sanitize(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0 != "\r" && $0 != "\n" && $0 != "\0" })
    }

    public static func reasonPhrase(for status: Int) -> String {
        switch status {
        case 100: "Continue"
        case 200: "OK"
        case 201: "Created"
        case 202: "Accepted"
        case 204: "No Content"
        case 301: "Moved Permanently"
        case 302: "Found"
        case 304: "Not Modified"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 409: "Conflict"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 422: "Unprocessable Content"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 503: "Service Unavailable"
        case 505: "HTTP Version Not Supported"
        default: "Status \(status)"
        }
    }
}

// MARK: - Parser

public enum HTTPParseError: Error, Sendable, Equatable {
    /// Anything that is not a valid HTTP/1.x request (400).
    case malformed(String)
    /// The header section exceeds the limit (431).
    case headersTooLarge
    /// Content-Length exceeds the body limit (413).
    case bodyTooLarge
    /// A feature this server does not implement, e.g. Transfer-Encoding (501).
    case unsupported(String)

    public var status: Int {
        switch self {
        case .malformed: 400
        case .headersTooLarge: 431
        case .bodyTooLarge: 413
        case .unsupported: 501
        }
    }

    public var message: String {
        switch self {
        case .malformed(let reason): "bad request: \(reason)"
        case .headersTooLarge: "header section too large"
        case .bodyTooLarge: "body too large"
        case .unsupported(let what): "not implemented: \(what)"
        }
    }

    public var response: HTTPResponse { .error(status, message) }
}

public enum HTTPParseResult: Sendable, Equatable {
    /// The request is not complete yet; read more bytes and parse the whole buffer again.
    case needMore
    case request(HTTPRequest)
    case error(HTTPParseError)
}

public enum HTTPParser {
    /// Limit for request line plus header fields (the terminating empty line included).
    public static let maxHeaderBytes = 16 * 1024
    /// Limit for the body, from Content-Length.
    public static let maxBodyBytes = 64 * 1024

    private static let tokenCharacters = Set(
        "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".unicodeScalars)

    /// Parses everything received so far on a connection. Bytes after the declared body are
    /// ignored (one request per connection).
    public static func parse(
        _ data: Data, maxHeaderBytes: Int = maxHeaderBytes, maxBodyBytes: Int = maxBodyBytes
    ) -> HTTPParseResult {
        let bytes = [UInt8](data)
        guard let headerEnd = headerTerminator(in: bytes, limit: maxHeaderBytes + 4) else {
            return bytes.count >= maxHeaderBytes + 4 ? .error(.headersTooLarge) : .needMore
        }
        guard let head = String(bytes: bytes[0..<(headerEnd - 4)], encoding: .utf8) else {
            return .error(.malformed("header section is not UTF-8"))
        }
        let lines = head.components(separatedBy: "\r\n")

        let requestLine: (method: String, target: String)
        switch parseRequestLine(lines[0]) {
        case .success(let value): requestLine = value
        case .failure(let error): return .error(error)
        }

        var headers: [String: String] = [:]
        var contentLengths: [String] = []
        for line in lines.dropFirst() {
            switch parseHeaderLine(line) {
            case .failure(let error):
                return .error(error)
            case .success(let (name, value)):
                if name == "content-length" { contentLengths.append(value) }
                if let existing = headers[name] {
                    headers[name] = existing + ", " + value
                } else {
                    headers[name] = value
                }
            }
        }

        if headers["transfer-encoding"] != nil { return .error(.unsupported("Transfer-Encoding")) }

        var length = 0
        if !contentLengths.isEmpty {
            let values = Set(contentLengths.flatMap { $0.split(separator: ",") }
                .map { $0.trimmingCharacters(in: .whitespaces) })
            guard values.count == 1, let text = values.first, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) })
            else { return .error(.malformed("invalid Content-Length")) }
            guard text.count <= 12, let value = Int(text) else { return .error(.bodyTooLarge) }
            length = value
        }
        if length > maxBodyBytes { return .error(.bodyTooLarge) }
        guard bytes.count - headerEnd >= length else { return .needMore }

        let target = requestLine.target
        let rawPath: Substring
        let query: String?
        if let mark = target.firstIndex(of: "?") {
            rawPath = target[..<mark]
            query = String(target[target.index(after: mark)...])
        } else {
            rawPath = Substring(target)
            query = nil
        }
        guard let path = rawPath.removingPercentEncoding else {
            return .error(.malformed("invalid percent-encoding in path"))
        }
        var segments: [String] = []
        for raw in rawPath.split(separator: "/", omittingEmptySubsequences: true) {
            guard let segment = raw.removingPercentEncoding else {
                return .error(.malformed("invalid percent-encoding in path"))
            }
            segments.append(segment)
        }

        return .request(HTTPRequest(
            method: requestLine.method, path: path, pathSegments: segments, query: query,
            headers: headers, body: Data(bytes[headerEnd..<(headerEnd + length)])))
    }

    /// Index just past the first CRLFCRLF, searching at most `limit` bytes.
    private static func headerTerminator(in bytes: [UInt8], limit: Int) -> Int? {
        let end = min(bytes.count, limit)
        guard end >= 4 else { return nil }
        var i = 0
        while i + 3 < end {
            if bytes[i] == 13, bytes[i + 1] == 10, bytes[i + 2] == 13, bytes[i + 3] == 10 {
                return i + 4
            }
            i += 1
        }
        return nil
    }

    private static func parseRequestLine(_ line: String) -> Result<(method: String, target: String), HTTPParseError> {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return .failure(.malformed("request line")) }
        let method = String(parts[0])
        let target = String(parts[1])
        let version = parts[2]
        guard !method.isEmpty, method.unicodeScalars.allSatisfy({ tokenCharacters.contains($0) }) else {
            return .failure(.malformed("method"))
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else {
            return .failure(.malformed("HTTP version"))
        }
        guard target.hasPrefix("/"),
              target.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F })
        else { return .failure(.malformed("request target")) }
        return .success((method, target))
    }

    private static func parseHeaderLine(_ line: String) -> Result<(String, String), HTTPParseError> {
        if line.hasPrefix(" ") || line.hasPrefix("\t") {
            return .failure(.malformed("folded header line"))
        }
        guard let colon = line.firstIndex(of: ":") else { return .failure(.malformed("header line")) }
        let name = line[..<colon]
        guard !name.isEmpty, name.unicodeScalars.allSatisfy({ tokenCharacters.contains($0) }) else {
            return .failure(.malformed("header name"))
        }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !value.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
            return .failure(.malformed("header value"))
        }
        return .success((name.lowercased(), value))
    }
}

// MARK: - Server

@MainActor
public final class LocalHTTPServer {
    public enum State: Sendable, Equatable {
        case stopped
        case starting
        /// Listening on 127.0.0.1 at `port` (the actual port when 0 was requested).
        case ready(port: UInt16)
        /// The listener cannot start yet (Network.framework may retry).
        case waiting(String)
        /// The listener failed, e.g. because the port is taken; `start` again to retry.
        case failed(String)
    }

    public typealias Handler = @MainActor (HTTPRequest) async -> HTTPResponse

    /// The port passed to `init`; 0 means any free port.
    public let requestedPort: UInt16
    public let readTimeout: TimeInterval
    public let maxConnections: Int

    public private(set) var state: State = .stopped {
        didSet {
            if state != oldValue { onStateChange?(state) }
        }
    }

    /// Called on every state change.
    public var onStateChange: (@MainActor (State) -> Void)?

    /// The bound port while ready.
    public var port: UInt16? {
        if case .ready(let port) = state { return port }
        return nil
    }

    private var listener: NWListener?
    private var handler: Handler?
    private var connections: [ObjectIdentifier: HTTPConnection] = [:]

    public init(port: UInt16, readTimeout: TimeInterval = 5, maxConnections: Int = 32) {
        self.requestedPort = port
        self.readTimeout = readTimeout
        self.maxConnections = maxConnections
    }

    /// Starts listening on 127.0.0.1 (replacing a running listener). Readiness and failures
    /// (port taken) arrive asynchronously through `state` / `onStateChange` and the log.
    public func start(handler: @escaping Handler) throws {
        stop()
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: requestedPort) ?? .any)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            SystemLog.log("http: cannot create listener on port \(requestedPort): \(error)")
            state = .failed("\(error)")
            throw error
        }
        self.listener = listener
        self.handler = handler
        listener.stateUpdateHandler = { [weak self, weak listener] newState in
            MainActor.assumeIsolated {
                guard let self, let listener, listener === self.listener else { return }
                self.listenerStateChanged(newState, listener)
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                guard let self else {
                    connection.cancel()
                    return
                }
                self.accept(connection)
            }
        }
        state = .starting
        listener.start(queue: .main)
    }

    /// Stops listening and drops open connections. Idempotent.
    public func stop() {
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        handler = nil
        let open = connections.values
        connections.removeAll()
        for connection in open { connection.close() }
        state = .stopped
    }

    private func listenerStateChanged(_ newState: NWListener.State, _ listener: NWListener) {
        switch newState {
        case .ready:
            let port = listener.port?.rawValue ?? requestedPort
            SystemLog.log("http: listening on 127.0.0.1:\(port)")
            state = .ready(port: port)
        case .waiting(let error):
            SystemLog.log("http: listener on port \(requestedPort) waiting: \(error)")
            state = .waiting("\(error)")
        case .failed(let error):
            SystemLog.log("http: listener on port \(requestedPort) failed: \(error)")
            listener.cancel()
            self.listener = nil
            state = .failed("\(error)")
        case .setup, .cancelled:
            break
        @unknown default:
            break
        }
    }

    private func accept(_ nwConnection: NWConnection) {
        guard let handler, connections.count < maxConnections else {
            SystemLog.log("http: connection refused (\(connections.count) open)")
            nwConnection.cancel()
            return
        }
        let connection = HTTPConnection(connection: nwConnection, handler: handler, readTimeout: readTimeout)
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.onClose = { [weak self] in self?.connections[key] = nil }
        connection.start()
    }
}

/// One accepted connection: read one request, answer it, close.
@MainActor
final class HTTPConnection {
    private enum Phase { case reading, handling, sending, draining, closed }

    /// After an error response, unread request bytes are drained for at most this long so the
    /// close does not turn into a reset that would hide the response from the client.
    static let lingerSeconds: TimeInterval = 2
    static let lingerMaxBytes = 1 << 20

    private let connection: NWConnection
    private let handler: LocalHTTPServer.Handler
    private let readTimeout: TimeInterval
    private var buffer = Data()
    private var drained = 0
    private var phase: Phase = .reading
    private var timer: DispatchWorkItem?
    var onClose: (() -> Void)?

    init(connection: NWConnection, handler: @escaping LocalHTTPServer.Handler, readTimeout: TimeInterval) {
        self.connection = connection
        self.handler = handler
        self.readTimeout = readTimeout
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .failed, .cancelled: self?.close()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        arm(after: readTimeout) { [weak self] in self?.readTimedOut() }
        receive()
    }

    func close() {
        guard phase != .closed else { return }
        phase = .closed
        timer?.cancel()
        timer = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        let onClose = self.onClose
        self.onClose = nil
        onClose?()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                self?.received(data, isComplete: isComplete, failed: error != nil)
            }
        }
    }

    private func received(_ data: Data?, isComplete: Bool, failed: Bool) {
        switch phase {
        case .reading:
            if let data { buffer.append(data) }
            switch HTTPParser.parse(buffer) {
            case .needMore:
                if failed || (isComplete && buffer.isEmpty) {
                    close()
                } else if isComplete {
                    respond(HTTPParseError.malformed("incomplete request").response, linger: false)
                } else {
                    receive()
                }
            case .request(let request):
                phase = .handling
                timer?.cancel()
                timer = nil
                let handler = self.handler
                Task { @MainActor [weak self] in
                    let response = await handler(request)
                    self?.respond(response, linger: false)
                }
            case .error(let error):
                SystemLog.log("http: rejected request: \(error.status) \(error.message)")
                respond(error.response, linger: !isComplete && !failed)
            }
        case .draining:
            drained += data?.count ?? 0
            if isComplete || failed || drained > Self.lingerMaxBytes {
                close()
            } else {
                receive()
            }
        case .handling, .sending, .closed:
            break
        }
    }

    private func readTimedOut() {
        guard phase == .reading else { return }
        if buffer.isEmpty {
            close()
        } else {
            respond(.error(408, "request timeout"), linger: false)
        }
    }

    private func respond(_ response: HTTPResponse, linger: Bool) {
        guard phase == .reading || phase == .handling else { return }
        phase = .sending
        timer?.cancel()
        timer = nil
        connection.send(
            content: response.serialized(), contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { [weak self] error in
                MainActor.assumeIsolated {
                    guard let self, self.phase == .sending else { return }
                    if linger, error == nil {
                        self.phase = .draining
                        self.arm(after: Self.lingerSeconds) { [weak self] in self?.close() }
                        self.receive()
                    } else {
                        self.close()
                    }
                }
            })
    }

    private func arm(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        timer?.cancel()
        let item = DispatchWorkItem { MainActor.assumeIsolated { action() } }
        timer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
}
