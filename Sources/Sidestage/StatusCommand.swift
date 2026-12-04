// `Sidestage status …` and `Sidestage announce …`: the command-line wrapper around the local
// API (wire format v1). It runs in its own process, reads port and token itself and talks to
// the running app over HTTP.

import Foundation
import SidestageCore

/// The JSON body of `PUT /v1/apps/{appID}/status`, as the CLI sends it.
struct StatusRequestBody: Encodable, Equatable {
    var state: String
    var flags: [String]?
    var prominence: String?
    var ttl: Double?
    var image: String?
    var mode: String?
    var effect: String?
    var color: String?
    var count: Int?
    var open: String?
}

/// The JSON body of `POST /v1/apps/{appID}/announce`.
struct AnnounceRequestBody: Encodable, Equatable {
    var text: String
    var seconds: Double?
    var open: String?
}

/// What a command line asks for.
enum CLIRequest: Equatable {
    case setStatus(app: AppID, StatusRequestBody)
    /// `source` nil clears the api status; "announce" an announcement's mark.
    case clearStatus(app: AppID, source: String? = nil)
    case list
    case announce(app: AppID, AnnounceRequestBody)
    case help

    var method: String {
        switch self {
        case .setStatus: "PUT"
        case .clearStatus: "DELETE"
        case .list, .help: "GET"
        case .announce: "POST"
        }
    }

    /// Path with the app id percent-encoded as one segment.
    var path: String {
        func segment(_ app: AppID) -> String {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "/?#%")
            return app.addingPercentEncoding(withAllowedCharacters: allowed) ?? app
        }
        switch self {
        case .setStatus(let app, _): return "/v1/apps/\(segment(app))/status"
        case .clearStatus(let app, let source):
            let path = "/v1/apps/\(segment(app))/status"
            guard let source else { return path }
            return path + "?source=" + (source.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? source)
        case .announce(let app, _): return "/v1/apps/\(segment(app))/announce"
        case .list, .help: return "/v1/status"
        }
    }

    var body: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        switch self {
        case .setStatus(_, let body): return try? encoder.encode(body)
        case .announce(_, let body): return try? encoder.encode(body)
        case .clearStatus, .list, .help: return nil
        }
    }
}

@MainActor
enum StatusCommand {
    static let usage = """
        usage:
          Sidestage status <appID> <state> [--flag f]… [--prominence normal|keep|top] [--ttl seconds]
                           [--image url] [--mode over|replace] [--effect glow|pulse] [--color c]
                           [--count n] [--open url]
          Sidestage status <appID> --clear [--source api|announce]
          Sidestage status --list
          Sidestage announce <appID> "text" [--seconds n] [--open url]
        """

    struct ParseError: Error, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// Parses the arguments after the binary name (`status …` or `announce …`).
    nonisolated static func parse(_ arguments: [String]) -> Result<CLIRequest, ParseError> {
        guard let command = arguments.first else { return .failure(ParseError("missing command")) }
        var positional: [String] = []
        var options: [String: String] = [:]
        var flags: [String] = []
        var switches = Set<String>()
        let valued: Set<String> = [
            "--flag", "--prominence", "--ttl", "--image", "--mode", "--effect", "--color", "--count",
            "--open", "--seconds", "--source",
        ]
        let booleans: Set<String> = ["--clear", "--list", "--help", "-h"]
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "--" {
                positional += arguments[index...]
                break
            }
            if booleans.contains(argument) {
                switches.insert(argument == "-h" ? "--help" : argument)
            } else if valued.contains(argument) {
                guard index < arguments.count else {
                    return .failure(ParseError("\(argument) needs a value"))
                }
                let value = arguments[index]
                index += 1
                if argument == "--flag" {
                    flags.append(value)
                } else {
                    options[argument] = value
                }
            } else if argument.hasPrefix("--") {
                return .failure(ParseError("unknown option \(argument)"))
            } else {
                positional.append(argument)
            }
        }
        if switches.contains("--help") { return .success(.help) }

        func number(_ name: String) -> Result<Double?, ParseError> {
            guard let text = options[name] else { return .success(nil) }
            guard let value = Double(text), value.isFinite else {
                return .failure(ParseError("\(name) must be a number"))
            }
            return .success(value)
        }
        func allowed(_ names: Set<String>) -> ParseError? {
            let extra = Set(options.keys).union(flags.isEmpty ? [] : ["--flag"]).subtracting(names)
            return extra.isEmpty ? nil : ParseError("\(extra.sorted().joined(separator: ", ")) not allowed here")
        }

        switch command {
        case "status":
            if switches.contains("--list") {
                guard positional.isEmpty, options.isEmpty, flags.isEmpty, !switches.contains("--clear") else {
                    return .failure(ParseError("--list takes no other arguments"))
                }
                return .success(.list)
            }
            guard let app = positional.first else { return .failure(ParseError("missing app id")) }
            if switches.contains("--clear") {
                guard positional.count == 1, Set(options.keys).isSubset(of: ["--source"]), flags.isEmpty else {
                    return .failure(ParseError("--clear takes only the app id and --source"))
                }
                if let source = options["--source"], !["api", "announce"].contains(source) {
                    return .failure(ParseError("--source must be api or announce"))
                }
                return .success(.clearStatus(app: app, source: options["--source"]))
            }
            guard positional.count == 2 else {
                return .failure(ParseError(positional.count < 2 ? "missing state" : "too many arguments"))
            }
            if let error = allowed([
                "--flag", "--prominence", "--ttl", "--image", "--mode", "--effect", "--color", "--count", "--open",
            ]) { return .failure(error) }
            let ttl: Double?
            switch number("--ttl") {
            case .success(let value): ttl = value
            case .failure(let error): return .failure(error)
            }
            var count: Int?
            if let text = options["--count"] {
                guard let value = Int(text) else { return .failure(ParseError("--count must be a whole number")) }
                count = value
            }
            return .success(.setStatus(app: app, StatusRequestBody(
                state: positional[1], flags: flags.isEmpty ? nil : flags,
                prominence: options["--prominence"], ttl: ttl, image: options["--image"],
                mode: options["--mode"], effect: options["--effect"], color: options["--color"],
                count: count, open: options["--open"])))
        case "announce":
            guard switches.isEmpty else { return .failure(ParseError("unknown option for announce")) }
            guard positional.count == 2 else {
                return .failure(ParseError(positional.count < 2 ? "missing app id or text" : "too many arguments (quote the text)"))
            }
            if let error = allowed(["--seconds", "--open"]) { return .failure(error) }
            let seconds: Double?
            switch number("--seconds") {
            case .success(let value): seconds = value
            case .failure(let error): return .failure(error)
            }
            return .success(.announce(
                app: positional[0],
                AnnounceRequestBody(text: positional[1], seconds: seconds, open: options["--open"])))
        default:
            return .failure(ParseError("unknown command \(command)"))
        }
    }

    /// Runs the command; returns the process exit code.
    static func run(_ arguments: [String]) -> Int32 {
        let request: CLIRequest
        switch parse(arguments) {
        case .failure(let error):
            printError("error: \(error.message)\n\n\(usage)")
            return 2
        case .success(.help):
            print(usage)
            return 0
        case .success(let parsed):
            request = parsed
        }
        let settings = SettingsStore(readOnly: true).settings
        if !settings.apiEnabled {
            printError("error: the status API is turned off (Settings → Status and calls)")
            return 1
        }
        guard let token = APIToken.load() else {
            printError("error: no API token at \(APIToken.defaultFileURL.path) — is Sidestage running?")
            return 1
        }
        let port = settings.effectiveAPIPort
        switch LocalAPIClient.send(
            method: request.method, path: request.path, body: request.body, port: port, token: token)
        {
        case .failure(let error):
            printError("error: \(error.message(port: port))")
            return 1
        case .success(let reply):
            guard (200..<300).contains(reply.status) else {
                let message = (try? JSONDecoder().decode([String: String].self, from: reply.body))?["error"]
                    ?? String(decoding: reply.body, as: UTF8.self)
                printError("error: \(message) (HTTP \(reply.status))")
                return 1
            }
            if request == .list { printList(reply.body) }
            return 0
        }
    }

    private static func printList(_ body: Data) {
        guard let report = try? StatusReport.decoder().decode(StatusReport.self, from: body) else {
            print(String(decoding: body, as: UTF8.self))
            return
        }
        if report.statuses.isEmpty {
            print("no statuses")
            return
        }
        for entry in report.statuses {
            let status = entry.status
            var parts = [entry.app, status.state]
            if !status.flags.isEmpty { parts.append("flags=" + status.flags.joined(separator: ",")) }
            parts.append("prominence=" + status.prominence.rawValue)
            parts.append("sources=" + entry.sources.map(\.rawValue).joined(separator: ","))
            if let expires = status.expiresAt {
                parts.append("expires-in=\(max(0, Int(expires.timeIntervalSinceNow.rounded())))s")
            }
            if let image = status.image { parts.append("image=" + image) }
            if let open = status.open { parts.append("open=" + open) }
            print(parts.joined(separator: "  "))
        }
    }

    private static func printError(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

/// A blocking HTTP client for the local API (CLI and `--dump` run outside the app).
enum LocalAPIClient {
    struct Reply {
        var status: Int
        var body: Data
    }

    enum ClientError: Error {
        case notRunning
        case other(String)

        func message(port: Int) -> String {
            switch self {
            case .notRunning:
                "Sidestage is not running (nothing listens on 127.0.0.1:\(port))"
            case .other(let text):
                text
            }
        }
    }

    static func send(
        method: String, path: String, body: Data? = nil, port: Int, token: String,
        timeout: TimeInterval = 5
    ) -> Result<Reply, ClientError> {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            return .failure(.other("invalid path \(path)"))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Reply, ClientError> = .failure(.other("no answer"))
        session.dataTask(with: request) { data, response, error in
            if let error = error as? URLError {
                switch error.code {
                case .cannotConnectToHost, .networkConnectionLost, .cannotFindHost:
                    result = .failure(.notRunning)
                default:
                    result = .failure(.other(error.localizedDescription))
                }
            } else if let error {
                result = .failure(.other(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse {
                result = .success(Reply(status: http.statusCode, body: data ?? Data()))
            }
            done.signal()
        }.resume()
        done.wait()
        return result
    }
}
