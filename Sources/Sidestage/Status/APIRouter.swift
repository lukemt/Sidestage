// The local status API, wire format v1 (rules 19, 24): authentication, browser origin checks,
// CORS, validation, and the calls into `StatusCenter` and the announcement presenter.
//
//   PUT    /v1/apps/{appID}/status    set a status (source api)
//   DELETE /v1/apps/{appID}/status    clear it (`?source=announce`: the announcement's mark)
//   POST   /v1/apps/{appID}/announce  show an announcement
//   GET    /v1/status                 the resolved statuses

import Foundation
import SidestageCore
import SidestageSystem

/// One app's resolved status as `GET /v1/status` reports it.
struct StatusReportEntry: Codable, Equatable {
    var app: AppID
    /// The sources that currently hold a status for the app, in resolution order.
    var sources: [StatusSource]
    var status: AppStatus
}

/// The body of `GET /v1/status`.
struct StatusReport: Codable, Equatable {
    var statuses: [StatusReportEntry]

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

@MainActor
final class APIRouter {
    nonisolated static let defaultTTL: TimeInterval = 30
    nonisolated static let ttlRange: ClosedRange<Double> = 1...3600
    nonisolated static let maxStateLength = 64
    nonisolated static let defaultSeconds: TimeInterval = 8
    nonisolated static let secondsRange: ClosedRange<Double> = 1...60
    nonisolated static let maxTextLength = 500

    /// Shows `POST …/announce` calls. Without one they are answered 503.
    var announcementPresenter: AnnouncementPresenting?

    private let center: StatusCenter
    private let settings: () -> SidestageSettings
    private let token: String
    private let now: () -> Date
    private let log: Log?

    init(
        center: StatusCenter, settings: @escaping () -> SidestageSettings, token: String,
        now: @escaping () -> Date = Date.init, log: Log? = nil
    ) {
        self.center = center
        self.settings = settings
        self.token = token
        self.now = now
        self.log = log
    }

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        // Spike S14/S15 (SpacesDragSpike.swift): run one command in this process, which has the
        // Accessibility grant. Body: a JSON array of the command's words. Never from a web page.
        if request.pathSegments == ["v1", "debug", "spike-spaces"], request.method == "POST",
           request.header("Origin") == nil, Self.isAuthorized(request.header("Authorization"), token: token) {
            guard let args = try? JSONDecoder().decode([String].self, from: request.body) else {
                return .error(400, "body must be a JSON array of strings")
            }
            log?.write("SPIKE spike-spaces \(args.joined(separator: " "))")
            let lines = await Task.detached { () -> [String] in
                var lines: [String] = []
                SpacesDragSpike.run(args) { lines.append($0) }
                return lines
            }.value
            return HTTPResponse(
                status: 200, headers: ["Content-Type": "text/plain; charset=utf-8"],
                body: Data((lines.joined(separator: "\n") + "\n").utf8))
        }
        let origin = request.header("Origin")
        var response = route(request, origin: origin)
        // Browsers may read the answer only when the origin is allowed.
        if let origin, isAllowed(origin) {
            response.headers["Access-Control-Allow-Origin"] = origin
            response.headers["Vary"] = "Origin"
        }
        if response.status >= 400 {
            log?.write("API \(request.method) \(request.path) -> \(response.status)")
        }
        return response
    }

    private func isAllowed(_ origin: String) -> Bool {
        settings().apiAllowedOrigins.contains(origin)
    }

    private func route(_ request: HTTPRequest, origin: String?) -> HTTPResponse {
        // A web page may call only from an origin the user allowed.
        if let origin, !isAllowed(origin) {
            return .error(403, "origin not allowed")
        }
        if request.method == "OPTIONS" {
            // CORS preflight (with Chrome's private network access): no token, nothing revealed.
            var headers = ["Allow": "GET, PUT, POST, DELETE, OPTIONS"]
            if origin != nil {
                headers["Access-Control-Allow-Methods"] = "GET, PUT, POST, DELETE, OPTIONS"
                headers["Access-Control-Allow-Headers"] = "Authorization, Content-Type"
                headers["Access-Control-Allow-Private-Network"] = "true"
                headers["Access-Control-Max-Age"] = "600"
            }
            return .empty(status: 204, headers: headers)
        }
        guard Self.isAuthorized(request.header("Authorization"), token: token) else {
            return .error(401, "missing or wrong token", headers: ["WWW-Authenticate": "Bearer"])
        }
        let segments = request.pathSegments
        if segments == ["v1", "status"] {
            guard request.method == "GET" else { return methodNotAllowed("GET") }
            return statusReport()
        }
        guard segments.count == 4, segments[0] == "v1", segments[1] == "apps" else {
            return .error(404, "no such endpoint")
        }
        let app = segments[2]
        switch segments[3] {
        case "status":
            guard request.method == "PUT" || request.method == "DELETE" else {
                return methodNotAllowed("PUT, DELETE")
            }
            if let error = Self.validateAppID(app) { return .error(400, error) }
            if request.method == "DELETE" {
                // The api status by default; `?source=announce` takes an announcement's mark
                // off (rule 24). The microphone detector's status is not the API's to clear.
                let source: StatusSource
                switch request.queryParameters["source"] {
                case nil, "api": source = .api
                case "announce": source = .announce
                default: return .error(400, "source must be api or announce")
                }
                center.clear(app: app, source: source)
                return .empty()
            }
            switch Self.parseStatus(request.body, now: now()) {
            case .failure(let error):
                return .error(400, error.message)
            case .success(let status):
                center.set(status, for: app, source: .api)
                return .empty()
            }
        case "announce":
            guard request.method == "POST" else { return methodNotAllowed("POST") }
            if let error = Self.validateAppID(app) { return .error(400, error) }
            switch Self.parseAnnouncement(request.body, app: app) {
            case .failure(let error):
                return .error(400, error.message)
            case .success(let announcement):
                guard let presenter = announcementPresenter else {
                    return .error(503, "announcements are not available")
                }
                log?.write("API announce app=\(app) seconds=\(Int(announcement.seconds))")
                presenter.present(announcement)
                return .empty(status: 202)
            }
        default:
            return .error(404, "no such endpoint")
        }
    }

    private func methodNotAllowed(_ allowed: String) -> HTTPResponse {
        .error(405, "method not allowed", headers: ["Allow": allowed])
    }

    private func statusReport() -> HTTPResponse {
        let resolved = center.resolved
        let entries = resolved.keys.sorted().map { app in
            StatusReportEntry(
                app: app,
                sources: StatusSource.allCases.filter { center.status(of: app, source: $0) != nil },
                status: resolved[app]!)
        }
        return .json(StatusReport(statuses: entries), encoder: StatusReport.encoder())
    }

    // MARK: Authentication

    /// `Authorization: Bearer <token>`, compared in constant time.
    nonisolated static func isAuthorized(_ header: String?, token: String) -> Bool {
        guard let header, !token.isEmpty else { return false }
        let prefix = "bearer "
        guard header.count > prefix.count, header.lowercased().hasPrefix(prefix) else { return false }
        let sent = header.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return constantTimeEqual(Array(sent.utf8), Array(token.utf8))
    }

    /// Compares every byte whatever the first difference; only the length leaks.
    nonisolated static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        var difference = UInt8(truncatingIfNeeded: a.count ^ b.count)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            difference |= x ^ y
        }
        return difference == 0 && a.count == b.count
    }

    // MARK: Validation

    struct ValidationError: Error, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// Item keys join app ids with "+", so an id may not contain one.
    nonisolated static func validateAppID(_ app: String) -> String? {
        if app.trimmingCharacters(in: .whitespaces).isEmpty { return "app id is empty" }
        if app.contains("+") { return "app id must not contain \"+\"" }
        return nil
    }

    nonisolated static func parseStatus(_ body: Data, now: Date) -> Result<AppStatus, ValidationError> {
        do {
            let json = try object(body)
            guard let state = try string(json, "state")?.trimmingCharacters(in: .whitespaces),
                  !state.isEmpty
            else { throw ValidationError("state is required") }
            guard state.count <= maxStateLength else {
                throw ValidationError("state is longer than \(maxStateLength) characters")
            }
            var flags: [String] = []
            if let raw = json["flags"], !(raw is NSNull) {
                guard let list = raw as? [Any], list.allSatisfy({ $0 is String }) else {
                    throw ValidationError("flags must be a list of strings")
                }
                flags = list.compactMap { $0 as? String }
            }
            let prominence = try enumValue(json, "prominence", StatusProminence.self) ?? .normal
            let ttl = try number(json, "ttl") ?? defaultTTL
            let image = try string(json, "image")
            if let image {
                guard let url = URL(string: image),
                      ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "")
                else { throw ValidationError("image must be an http, https or file URL") }
            }
            let mode = try enumValue(json, "mode", StatusImageMode.self) ?? .over
            let effect = try enumValue(json, "effect", StatusEffect.self)
            let color = try string(json, "color")
            if let color, StatusColor.parse(color) == nil {
                throw ValidationError(
                    "color must be #RRGGBB or one of "
                        + StatusColor.named.keys.sorted().joined(separator: ", "))
            }
            var count: Int?
            if let value = try number(json, "count") {
                guard value >= 0, value == value.rounded(), value <= Double(Int32.max) else {
                    throw ValidationError("count must be a whole number of at least 0")
                }
                count = Int(value)
            }
            let open = try openURL(json)
            let seconds = min(max(ttl, ttlRange.lowerBound), ttlRange.upperBound)
            return .success(AppStatus(
                state: state, flags: flags, prominence: prominence, image: image, mode: mode,
                effect: effect, color: color, count: count, open: open?.absoluteString,
                startedAt: now, expiresAt: now.addingTimeInterval(seconds)))
        } catch let error as ValidationError {
            return .failure(error)
        } catch {
            return .failure(ValidationError("\(error)"))
        }
    }

    nonisolated static func parseAnnouncement(_ body: Data, app: AppID) -> Result<Announcement, ValidationError> {
        do {
            let json = try object(body)
            guard let text = try string(json, "text")?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty
            else { throw ValidationError("text is required") }
            guard text.count <= maxTextLength else {
                throw ValidationError("text is longer than \(maxTextLength) characters")
            }
            let seconds = min(max(try number(json, "seconds") ?? defaultSeconds, secondsRange.lowerBound), secondsRange.upperBound)
            return .success(Announcement(appID: app, text: text, seconds: seconds, open: try openURL(json)))
        } catch let error as ValidationError {
            return .failure(error)
        } catch {
            return .failure(ValidationError("\(error)"))
        }
    }

    private nonisolated static func object(_ body: Data) throws -> [String: Any] {
        guard !body.isEmpty else { throw ValidationError("body must be a JSON object") }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw ValidationError("body must be a JSON object")
        }
        return json
    }

    private nonisolated static func string(_ json: [String: Any], _ key: String) throws -> String? {
        guard let raw = json[key], !(raw is NSNull) else { return nil }
        guard let value = raw as? String else { throw ValidationError("\(key) must be a string") }
        return value
    }

    private nonisolated static func number(_ json: [String: Any], _ key: String) throws -> Double? {
        guard let raw = json[key], !(raw is NSNull) else { return nil }
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite
        else { throw ValidationError("\(key) must be a number") }
        return value.doubleValue
    }

    private nonisolated static func enumValue<T: RawRepresentable & CaseIterable>(
        _ json: [String: Any], _ key: String, _ type: T.Type
    ) throws -> T? where T.RawValue == String {
        guard let text = try string(json, key) else { return nil }
        guard let value = T(rawValue: text) else {
            throw ValidationError(
                "\(key) must be one of " + T.allCases.map(\.rawValue).joined(separator: ", "))
        }
        return value
    }

    private nonisolated static func openURL(_ json: [String: Any]) throws -> URL? {
        guard let text = try string(json, "open") else { return nil }
        guard let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty else {
            throw ValidationError("open must be a URL with a scheme")
        }
        return url
    }
}

/// The API token: 32 random bytes as hex in a file only the user can read.
enum APIToken {
    static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sidestage/api-token")
    }

    /// The token stored at `url`, nil when there is none (or it is empty).
    static func load(at url: URL = defaultFileURL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        return text
    }

    /// The token at `url`, creating the file (mode 0600) with a new token when it is missing
    /// or empty. An existing file is set to mode 0600.
    static func loadOrCreate(at url: URL = defaultFileURL) throws -> String {
        let manager = FileManager.default
        if let token = load(at: url) {
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return token
        }
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let token = generate()
        try? manager.removeItem(at: url)
        guard manager.createFile(
            atPath: url.path, contents: Data((token + "\n").utf8),
            attributes: [.posixPermissions: 0o600])
        else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path]) }
        return token
    }

    /// 32 bytes from the system's cryptographic random source, as 64 hex digits.
    static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }
            .joined()
    }
}
