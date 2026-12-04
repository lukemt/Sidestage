// The helper's main loop: keep a session to the Discord app and mirror the voice state into
// Sidestage's status for com.hnc.Discord.

import Foundation
import SidestageDiscordKit

final class Daemon {
    static let configCheckInterval: TimeInterval = 30
    static let discordCheckInterval: TimeInterval = 5

    let paths: HelperPaths
    let log: HelperLog
    private let tokens: TokenStore
    private let sidestage: SidestageClient
    private var planner = ReportPlanner()
    private var throttle = PromptThrottle()
    private var backoff = ReconnectBackoff()
    private var voice = VoiceState()
    /// The last waiting condition logged, so a condition is logged once, not on every retry.
    private var condition: String?
    /// The last report line logged (action and outcome).
    private var lastReportLog: String?
    private let stopFlag = StopFlag()
    private let parentAtStart = getppid()
    private var signalSources: [DispatchSourceSignal] = []

    init(paths: HelperPaths) {
        self.paths = paths
        log = HelperLog(fileURL: paths.log)
        tokens = TokenStore(paths: paths)
        sidestage = SidestageClient(paths: paths)
    }

    func run() -> Never {
        installSignalHandlers()
        log.write("START pid=\(getpid()) parent=\(parentAtStart)")
        do {
            while true {
                try runOnce()
            }
        } catch {
            shutDown()
        }
    }

    /// One pass: find config and Discord, run a session until it ends, wait.
    private func runOnce() throws {
        guard let config = loadConfig() else {
            note("IDLE no configuration at \(paths.config.path); checking every 30 s (run `sidestage-discord setup <client id> <client secret>`)")
            try wait(Self.configCheckInterval)
            return
        }
        guard let socketPath = DiscordSocketLocator.find(
            in: DiscordSocketLocator.temporaryFolders(), exists: { FileManager.default.fileExists(atPath: $0) })
        else {
            note("WAIT Discord is not running (no discord-ipc socket); checking every 5 s")
            try wait(Self.discordCheckInterval)
            return
        }
        if !throttle.mayPrompt(now: Date()), tokens.load(clientID: config.clientID, log: log.write) == nil {
            note("WAIT no token; next approval prompt possible at \(TokenStore.format(throttle.nextAllowed(now: Date())))")
            try wait(Self.discordCheckInterval)
            return
        }

        var session: DiscordSession?
        do {
            let current = try DiscordSession(socketPath: socketPath, config: config, tokens: tokens, log: log.write)
            session = current
            try runSession(current)
        } catch SessionError.stop {
            session?.close()
            throw SessionError.stop
        } catch SessionError.approvalThrottled {
            session?.close()
            endSession()
        } catch DiscordIPCSocket.SocketError.connect(let code) {
            // A socket file left behind by a Discord that quit: same as not running.
            note("WAIT Discord does not accept connections (errno \(code)); checking every 5 s")
            endSession()
            try wait(Self.discordCheckInterval)
        } catch {
            session?.close()
            log.write("DISCORD session ended: \(error)")
            endSession()
            try wait(backoff.nextDelay())
            return
        }
    }

    private func runSession(_ session: DiscordSession) throws {
        let client = session.client
        client.idle = { [unowned self] in try idleTick() }
        client.onEvent = { [unowned self] message in
            if let event = message.voiceEvent { apply(event) }
        }
        try session.handshake()
        let user = try session.authenticate(mayPrompt: { [unowned self] in
            let now = Date()
            guard throttle.mayPrompt(now: now) else { return false }
            throttle.recordPrompt(now: now)
            return true
        })
        for event in try session.readVoiceState() { apply(event) }
        try session.subscribe()
        condition = nil
        backoff.reset()
        log.write("DISCORD connected as \(user): \(voice.summary)")
        while true {
            try client.pump(for: Self.discordCheckInterval)
            if loadConfig() != session.config { throw SessionError.configChanged }
        }
    }

    /// The session is gone: forget the voice state, take the status away.
    private func endSession() {
        if voice != VoiceState() { log.write("VOICE unknown (no session)") }
        voice = VoiceState()
        planner.setDesired(nil)
        report()
    }

    private func apply(_ event: VoiceEvent) {
        let before = voice
        voice.apply(event)
        if voice.summary != before.summary { log.write("VOICE \(voice.summary)") }
        planner.setDesired(voice.desiredStatus)
        report()
    }

    /// Sends what is due to Sidestage. Logs only when the action or its outcome changes.
    private func report() {
        let now = Date()
        guard let action = planner.nextAction(now: now) else { return }
        let outcome = sidestage.send(action)
        planner.record(action, succeeded: outcome == .ok, now: now)
        let text: String
        switch action {
        case .put(let status): text = "REPORT call flags=[\(status.flags.joined(separator: ","))]"
        case .delete: text = "REPORT clear"
        }
        let line = text + " -> " + outcome.logText
        if line != lastReportLog {
            log.write(line)
            lastReportLog = line
        }
    }

    /// Runs while waiting: stop requests, the refresh tick of the report.
    private func idleTick() throws {
        if stopFlag.isSet { throw SessionError.stop }
        if parentAtStart != 1 && getppid() != parentAtStart {
            log.write("STOP the parent process is gone")
            throw SessionError.stop
        }
        report()
    }

    private func wait(_ seconds: TimeInterval) throws {
        let deadline = Date().addingTimeInterval(seconds)
        while deadline.timeIntervalSinceNow > 0 {
            try idleTick()
            Thread.sleep(forTimeInterval: min(0.5, max(0, deadline.timeIntervalSinceNow)))
        }
    }

    private func note(_ line: String) {
        guard line != condition else { return }
        condition = line
        log.write(line)
    }

    private func loadConfig() -> DiscordConfig? {
        (try? Data(contentsOf: paths.config)).flatMap(DiscordConfig.decode)
    }

    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .global())
            source.setEventHandler { [stopFlag] in stopFlag.set() }
            source.resume()
            signalSources.append(source)
        }
    }

    private func shutDown() -> Never {
        log.write("STOP clearing the status")
        _ = sidestage.send(.delete, timeout: 2)
        log.write("EXIT")
        exit(0)
    }
}

final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
