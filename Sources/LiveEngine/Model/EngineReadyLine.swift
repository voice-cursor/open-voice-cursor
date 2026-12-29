import Foundation
import Providers

/// One connection to the model, opened before a session needs it. Opening one takes about a second, which the user
/// would otherwise wait out after the first request. It carries the fixed instructions and nothing of the user's.
public final class EngineReadyLine {
    public static let shared = EngineReadyLine()

    /// A connection and the empty reply on it that already holds the instructions.
    internal struct Line {
        internal let channel: EngineDesktopSocket
        internal let response: String?
    }

    private struct Terms: Equatable {
        let key: String?, model: String, effort: String, isFast: Bool, instructions: String

        init(_ config: ProviderConfig, _ settings: EngineSettings) {
            (key, model, effort, isFast) = (config.apiKey, settings.model, settings.effort, settings.fastTier)
            instructions = EngineInstructions.text(settings)
        }
    }

    private struct Waiting {
        let terms: Terms, provider: EngineProvider, opened: ContinuousClock.Instant
        let line: Task<Line?, Never>
    }

    /// OpenAI ends a connection after 60 minutes, and a session needs some of that for itself.
    private static let lifetime = Swift.Duration.seconds(30 * 60)
    private var waiting: Waiting?
    private var renewal: Task<Void, Never>?

    private init() {}
    nonisolated deinit {}

    /// Has a connection ready for the next session. One that fits and still works stays as it is.
    public func open(_ config: ProviderConfig, settings: EngineSettings) {
        // Only OpenAI keeps a connection open.
        guard config.service.keepsSession else { return close() }
        let terms = Terms(config, settings)
        if let waiting, waiting.terms == terms, waiting.opened.duration(to: .now) < Self.lifetime {
            // Whether it still works is only known by asking. A dead one, as after sleep, is replaced.
            Task { [weak self] in
                let line = await waiting.line.value
                if let line, await line.channel.answers() { return }
                guard let self, self.waiting?.line == waiting.line else { return }
                close()
                // One new attempt for each call: without a network this would never end.
                start(terms, config: config, settings: settings)
            }
            return
        }
        close()
        start(terms, config: config, settings: settings)
    }

    private func start(_ terms: Terms, config: ProviderConfig, settings: EngineSettings) {
        guard waiting == nil else { return }
        let provider = EngineProvider(config)
        guard let socket = try? provider.connect() else { return provider.close() }
        waiting = Waiting(terms: terms, provider: provider, opened: .now, line: Task { await Self.prepare(socket, settings: settings) })
        renewal = Task { [weak self] in
            try? await Task.sleep(for: Self.lifetime)
            guard !Task.isCancelled, let self else { return }
            close()
            start(terms, config: config, settings: settings)
        }
    }

    public func close() {
        renewal?.cancel()
        renewal = nil
        waiting?.line.cancel()
        waiting?.provider.close()
        waiting = nil
    }

    /// Hands the connection to a session, which then owns it. Nil when there is none that fits or answers.
    internal func take(_ config: ProviderConfig, settings: EngineSettings) async -> Line? {
        guard config.service.keepsSession else { return nil }
        let terms = Terms(config, settings)
        guard let ready = waiting else {
            return nil
        }
        guard ready.terms == terms else {
            close()
            return nil
        }
        waiting = nil
        renewal?.cancel()
        renewal = nil
        guard let line = await ready.line.value, await line.channel.answers() else {
            EngineLog.log.notice("Ready line dead")
            ready.provider.close()
            return nil
        }
        // The connection lives on without the client that opened it.
        ready.provider.finish()
        return line
    }

    /// The instructions go ahead without asking for a reply. When that fails the open connection is still of use.
    private static func prepare(_ socket: URLSessionWebSocketTask, settings: EngineSettings) async -> Line? {
        let channel = EngineDesktopSocket(socket)
        let response = await channel.warmUp(settings)
        guard await channel.answers() else {
            EngineLog.log.notice("Ready line not opened")
            return nil
        }
        return Line(channel: channel, response: response)
    }
}
