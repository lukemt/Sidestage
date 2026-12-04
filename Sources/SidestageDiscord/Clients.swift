// HTTP for the helper: Sidestage's local API and Discord's token endpoint, both blocking.

import Foundation
import SidestageDiscordKit

enum BlockingHTTP {
    struct Reply {
        var status: Int
        var body: Data
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func send(_ request: URLRequest) -> Result<Reply, URLError> {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<Reply, URLError> = .failure(URLError(.unknown))
        session.dataTask(with: request) { data, response, error in
            if let error {
                result = .failure((error as? URLError) ?? URLError(.unknown))
            } else if let http = response as? HTTPURLResponse {
                result = .success(Reply(status: http.statusCode, body: data ?? Data()))
            }
            done.signal()
        }.resume()
        done.wait()
        return result
    }
}

/// Sends the Discord status to Sidestage. Port and token are read anew for every send.
struct SidestageClient {
    static let appID = "com.hnc.Discord"

    enum Outcome: Equatable {
        case ok
        case apiOff
        case noToken
        case unreachable
        case refused(Int, String)

        var logText: String {
            switch self {
            case .ok: "ok"
            case .apiOff: "the API is off in Sidestage's settings"
            case .noToken: "no API token (Sidestage not started yet?)"
            case .unreachable: "Sidestage not reachable"
            case .refused(let status, let message): "refused: HTTP \(status) \(message)"
            }
        }
    }

    let paths: HelperPaths

    func send(_ action: ReportAction, timeout: TimeInterval = 3) -> Outcome {
        let endpoint = SidestageEndpoint.fromSettings(try? Data(contentsOf: paths.sidestageSettings))
        guard endpoint.enabled else { return .apiOff }
        guard let raw = try? String(contentsOf: paths.sidestageAPIToken, encoding: .utf8) else { return .noToken }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty,
              let url = URL(string: "http://127.0.0.1:\(endpoint.port)/v1/apps/\(Self.appID)/status")
        else { return .noToken }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        switch action {
        case .put(let status):
            request.httpMethod = "PUT"
            request.httpBody = status.jsonBody()
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        case .delete:
            request.httpMethod = "DELETE"
        }
        switch BlockingHTTP.send(request) {
        case .failure:
            return .unreachable
        case .success(let reply):
            if (200..<300).contains(reply.status) { return .ok }
            let message = (try? JSONDecoder().decode([String: String].self, from: reply.body))?["error"] ?? ""
            return .refused(reply.status, message)
        }
    }
}

/// Discord's OAuth token endpoint.
enum OAuthClient {
    enum Failure: Error, CustomStringConvertible {
        /// No answer (network); worth trying again later.
        case network(String)
        /// Discord said no, e.g. `invalid_grant`.
        case refused(Int, String)

        var description: String {
            switch self {
            case .network(let text): "network error: \(text)"
            case .refused(let status, let error): "HTTP \(status) \(error)"
            }
        }
    }

    static func requestToken(
        _ fields: [(String, String)], clientID: String, previousRefreshToken: String? = nil
    ) -> Result<DiscordToken, Failure> {
        let requestedAt = Date()
        switch BlockingHTTP.send(DiscordOAuth.request(fields)) {
        case .failure(let error):
            return .failure(.network(error.localizedDescription))
        case .success(let reply):
            if (200..<300).contains(reply.status),
               let token = DiscordToken.fromTokenResponse(
                   reply.body, clientID: clientID, receivedAt: requestedAt,
                   previousRefreshToken: previousRefreshToken)
            {
                return .success(token)
            }
            // Only the error name is kept; the body is never logged as a whole.
            let object = (try? JSONSerialization.jsonObject(with: reply.body)) as? [String: Any]
            return .failure(.refused(reply.status, (object?["error"] as? String) ?? "unexpected answer"))
        }
    }
}

/// The token cache, with the one-time import of the spike's token.
final class TokenStore {
    let paths: HelperPaths
    /// The spike's token is offered once per process: if it was imported and then rejected,
    /// it is not imported again.
    private var spikeOffered = false

    init(paths: HelperPaths) {
        self.paths = paths
    }

    /// The token for `clientID`; imports the spike's token when there is no usable own one.
    func load(clientID: String, log: (String) -> Void) -> DiscordToken? {
        let own = (try? Data(contentsOf: paths.tokenCache)).flatMap(DiscordToken.decode)
        let spike = spikeOffered ? nil : spikeToken()
        let choice = TokenSelection.choose(own: own, spike: spike, clientID: clientID)
        if choice.imported { spikeOffered = true }
        if choice.imported, let token = choice.token {
            do {
                try save(token)
                log("AUTH imported the token cached by spike S11 (expires \(Self.format(token.expiresAt)))")
            } catch {
                log("AUTH cannot write \(paths.tokenCache.path): \(error)")
            }
        }
        return choice.token
    }

    func spikeToken() -> DiscordToken? {
        let url = paths.spikeTokenCache
        guard let data = try? Data(contentsOf: url) else { return nil }
        let written = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return DiscordToken.fromSpikeCache(data, writtenAt: written ?? Date())
    }

    func save(_ token: DiscordToken) throws {
        try SecureFile.write(token.encoded(), to: paths.tokenCache)
    }

    func discard() {
        try? FileManager.default.removeItem(at: paths.tokenCache)
    }

    static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}
