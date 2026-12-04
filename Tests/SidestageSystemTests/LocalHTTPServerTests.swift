import Foundation
import Network
import Testing
@testable import SidestageSystem

private func raw(_ text: String) -> Data { Data(text.utf8) }

private func request(_ result: HTTPParseResult) -> HTTPRequest? {
    if case .request(let request) = result { return request }
    return nil
}

@Suite("HTTP parser")
struct HTTPParserTests {
    @Test func completeRequestWithBody() throws {
        let result = HTTPParser.parse(raw(
            "PUT /v1/apps/com.example/status HTTP/1.1\r\nHost: 127.0.0.1\r\n"
                + "Content-Type: application/json\r\nContent-Length: 15\r\n\r\n{\"state\":\"x\"}  "))
        let req = try #require(request(result))
        #expect(req.method == "PUT")
        #expect(req.path == "/v1/apps/com.example/status")
        #expect(req.pathSegments == ["v1", "apps", "com.example", "status"])
        #expect(req.query == nil)
        #expect(req.body == raw("{\"state\":\"x\"}  "))
        #expect(req.header("host") == "127.0.0.1")
    }

    @Test func noBodyWithoutContentLength() throws {
        let req = try #require(request(HTTPParser.parse(raw("GET /v1/status HTTP/1.1\r\n\r\n"))))
        #expect(req.method == "GET")
        #expect(req.body.isEmpty)
        let options = try #require(request(HTTPParser.parse(raw("OPTIONS /v1/status HTTP/1.1\r\nOrigin: x\r\n\r\n"))))
        #expect(options.method == "OPTIONS")
    }

    @Test func splitAcrossChunks() throws {
        let full = raw("POST /a HTTP/1.1\r\nContent-Length: 5\r\n\r\nhello")
        for cut in 0..<full.count {
            #expect(HTTPParser.parse(full.prefix(cut)) == .needMore, "cut at \(cut)")
        }
        let req = try #require(request(HTTPParser.parse(full)))
        #expect(req.body == raw("hello"))
        // Bytes past the declared body are ignored.
        #expect(request(HTTPParser.parse(full + raw("GET / HTTP/1.1\r\n\r\n")))?.body == raw("hello"))
    }

    @Test func contentLengthErrors() {
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: 65537\r\n\r\n")) == .error(.bodyTooLarge))
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: 99999999999999999999\r\n\r\n")) == .error(.bodyTooLarge))
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: 65536\r\n\r\n")) == .needMore)
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: -1\r\n\r\n")) == .error(.malformed("invalid Content-Length")))
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: abc\r\n\r\n")) == .error(.malformed("invalid Content-Length")))
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nab")) == .error(.malformed("invalid Content-Length")))
        #expect(request(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nContent-Length: 2\r\nContent-Length: 2\r\n\r\nab")))?.body == raw("ab"))
        #expect(HTTPParser.parse(raw("PUT / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")) == .error(.unsupported("Transfer-Encoding")))
        #expect(HTTPParseError.bodyTooLarge.status == 413)
    }

    @Test func headerLimit() {
        let big = String(repeating: "a", count: HTTPParser.maxHeaderBytes)
        #expect(HTTPParser.parse(raw("GET / HTTP/1.1\r\nX-Big: \(big)")) == .error(.headersTooLarge))
        #expect(HTTPParser.parse(raw("GET / HTTP/1.1\r\nX-Big: \(big)\r\n\r\n")) == .error(.headersTooLarge))
        #expect(HTTPParseError.headersTooLarge.status == 431)
    }

    @Test func badRequestLines() {
        for line in [
            "GET /\r\n\r\n", "GET / HTTP/1.1 extra\r\n\r\n", "GET  / HTTP/1.1\r\n\r\n", "\r\n\r\n",
            "GET / HTTP/2.0\r\n\r\n", "GET http://x/ HTTP/1.1\r\n\r\n", "G(T / HTTP/1.1\r\n\r\n",
            "GET /a b HTTP/1.1\r\n\r\n",
        ] {
            let result = HTTPParser.parse(raw(line))
            guard case .error(let error) = result else {
                Issue.record("accepted \(line.debugDescription)")
                continue
            }
            #expect(error.status == 400)
        }
    }

    @Test func badHeaderLines() {
        for header in ["NoColon", "Bad Name: x", ": empty", " folded: x", "X: a\rb"] {
            let result = HTTPParser.parse(raw("GET / HTTP/1.1\r\n\(header)\r\n\r\n"))
            guard case .error(let error) = result else {
                Issue.record("accepted \(header.debugDescription)")
                continue
            }
            #expect(error.status == 400)
        }
    }

    @Test func headersCaseInsensitive() throws {
        let req = try #require(request(HTTPParser.parse(raw(
            "GET / HTTP/1.1\r\nAuthorization:   Bearer abc \r\nX-Multi: 1\r\nx-multi: 2\r\n\r\n"))))
        #expect(req.header("authorization") == "Bearer abc")
        #expect(req.header("AUTHORIZATION") == "Bearer abc")
        #expect(req.header("X-Multi") == "1, 2")
        #expect(req.header("missing") == nil)
        let built = HTTPRequest(method: "GET", path: "/", headers: ["Origin": "o"])
        #expect(built.header("origin") == "o")
    }

    @Test func percentDecodingAndQuery() throws {
        let req = try #require(request(HTTPParser.parse(raw(
            "GET /v1/apps/pid%3A42/a%2Fb/caf%C3%A9?x=1&y=a%20b+c&x=2&flag HTTP/1.1\r\n\r\n"))))
        #expect(req.path == "/v1/apps/pid:42/a/b/café")
        #expect(req.pathSegments == ["v1", "apps", "pid:42", "a/b", "café"])
        #expect(req.query == "x=1&y=a%20b+c&x=2&flag")
        #expect(req.queryParameters == ["x": "1", "y": "a b c", "flag": ""])
        #expect(HTTPParser.parse(raw("GET /bad%zz HTTP/1.1\r\n\r\n")) == .error(.malformed("invalid percent-encoding in path")))
        let empty = try #require(request(HTTPParser.parse(raw("GET /? HTTP/1.1\r\n\r\n"))))
        #expect(empty.query == "")
        #expect(empty.queryParameters.isEmpty)
    }
}

@Suite("HTTP response")
struct HTTPResponseTests {
    @Test func serialisation() {
        let response = HTTPResponse(
            status: 200, headers: ["X-B": "2", "a-header": "1", "Content-Length": "999", "connection": "keep-alive"],
            body: raw("hi"))
        let text = String(decoding: response.serialized(), as: UTF8.self)
        #expect(text == "HTTP/1.1 200 OK\r\na-header: 1\r\nX-B: 2\r\nContent-Length: 2\r\nConnection: close\r\n\r\nhi")
    }

    @Test func emptyAndUnknownStatus() {
        #expect(String(decoding: HTTPResponse.empty().serialized(), as: UTF8.self)
            == "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        #expect(String(decoding: HTTPResponse(status: 299).serialized(), as: UTF8.self).hasPrefix("HTTP/1.1 299 Status 299\r\n"))
    }

    @Test func headerInjectionStripped() {
        let response = HTTPResponse(status: 200, headers: ["X-Evil": "a\r\nSet-Cookie: b"])
        let text = String(decoding: response.serialized(), as: UTF8.self)
        #expect(text.contains("X-Evil: aSet-Cookie: b\r\n"))
        #expect(!text.contains("\r\nSet-Cookie"))
    }

    @Test func jsonConveniences() throws {
        struct Body: Encodable { var ok: Bool }
        let response = HTTPResponse.json(Body(ok: true), status: 201)
        #expect(response.status == 201)
        #expect(response.headers["Content-Type"] == "application/json; charset=utf-8")
        #expect(response.body == raw("{\"ok\":true}"))
        let error = HTTPResponse.error(404, "no such app")
        let object = try JSONSerialization.jsonObject(with: error.body) as? [String: String]
        #expect(object == ["error": "no such app"])
        #expect(HTTPParseError.bodyTooLarge.response.status == 413)
    }
}

// MARK: - Live loopback

@MainActor
private final class Seen { var requests: [HTTPRequest] = [] }

@MainActor
private func waitUntil(_ seconds: Double = 3.0, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.connectionProxyDictionary = [:]
    configuration.timeoutIntervalForRequest = 10
    return URLSession(configuration: configuration)
}()

/// Sends raw bytes and reads until the server closes.
private func rawExchange(port: UInt16, _ bytes: Data) async throws -> String {
    let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
    connection.start(queue: .global())
    defer { connection.cancel() }
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        connection.send(content: bytes, completion: .contentProcessed { error in
            if let error { cont.resume(throwing: error) } else { cont.resume() }
        })
    }
    var received = Data()
    while true {
        let (data, done): (Data?, Bool) = try await withCheckedThrowingContinuation { cont in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error { cont.resume(throwing: error) } else { cont.resume(returning: (data, isComplete)) }
            }
        }
        if let data { received.append(data) }
        if done { break }
    }
    return String(decoding: received, as: UTF8.self)
}

@MainActor
@Suite("LocalHTTPServer", .serialized)
struct LocalHTTPServerTests {
    private func startServer(readTimeout: TimeInterval = 5, _ seen: Seen) async throws -> (LocalHTTPServer, UInt16) {
        let server = LocalHTTPServer(port: 0, readTimeout: readTimeout)
        try server.start { request in
            seen.requests.append(request)
            return .json(request.body, status: 201, headers: ["X-Method": request.method])
        }
        _ = await waitUntil { server.port != nil }
        let port = try #require(server.port)
        #expect(port != 0)
        return (server, port)
    }

    @Test func roundTrip() async throws {
        let seen = Seen()
        let (server, port) = try await startServer(seen)
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/apps/com.example/status?x=1")!)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
        request.httpBody = raw("{\"state\":\"working\"}")
        let (data, response) = try await session.data(for: request)
        let http = try #require(response as? HTTPURLResponse)

        #expect(http.statusCode == 201)
        #expect(http.value(forHTTPHeaderField: "X-Method") == "PUT")
        #expect(http.value(forHTTPHeaderField: "Connection") == "close")
        #expect(data == raw("{\"state\":\"working\"}"))
        #expect(seen.requests.count == 1)
        let got = try #require(seen.requests.first)
        #expect(got.method == "PUT")
        #expect(got.pathSegments == ["v1", "apps", "com.example", "status"])
        #expect(got.queryParameters == ["x": "1"])
        #expect(got.header("authorization") == "Bearer t")
        #expect(got.body == raw("{\"state\":\"working\"}"))
    }

    @Test func oversizedBodyIs413() async throws {
        let seen = Seen()
        let (server, port) = try await startServer(seen)
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/apps/x/status")!)
        request.httpMethod = "PUT"
        request.httpBody = Data(repeating: 0x41, count: HTTPParser.maxBodyBytes + 1)
        let (_, response) = try await session.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 413)
        #expect(seen.requests.isEmpty)
    }

    @Test func malformedAndTimeout() async throws {
        let seen = Seen()
        let (server, port) = try await startServer(readTimeout: 0.3, seen)
        defer { server.stop() }

        let bad = try await rawExchange(port: port, raw("NOT HTTP\r\n\r\n"))
        #expect(bad.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
        let slow = try await rawExchange(port: port, raw("GET / HTTP/1.1\r\n"))
        #expect(slow.hasPrefix("HTTP/1.1 408 Request Timeout\r\n"))
        let options = try await rawExchange(port: port, raw("OPTIONS /v1/status HTTP/1.1\r\n\r\n"))
        #expect(options.hasPrefix("HTTP/1.1 201 Created\r\n"))
        #expect(seen.requests.map(\.method) == ["OPTIONS"])
    }

    @Test func portTakenFailsAndStopIsIdempotent() async throws {
        let seen = Seen()
        let (first, port) = try await startServer(seen)
        defer { first.stop() }

        let second = LocalHTTPServer(port: port)
        var states: [LocalHTTPServer.State] = []
        second.onStateChange = { states.append($0) }
        try second.start { _ in .empty() }
        let failed = await waitUntil {
            if case .failed = second.state { return true }
            return false
        }
        #expect(failed, "states: \(states)")
        #expect(second.port == nil)
        second.stop()
        second.stop()
        #expect(second.state == .stopped)

        first.stop()
        first.stop()
        #expect(first.state == .stopped)
    }
}
