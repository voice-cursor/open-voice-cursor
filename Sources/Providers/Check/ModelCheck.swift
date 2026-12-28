import CoreGraphics
import Foundation

/// Asks a model for one click on a synthetic picture with a marker at a random place, and checks the answer. A model that
/// cannot see fails here instead of clicking blindly later. This is a connection check, not a benchmark.
public enum ModelCheck {
    /// Returns how the model names places in a picture.
    @discardableResult
    public static func run(_ config: ProviderConfig) async throws -> PictureGrid {
        try await run(config, transport: nil)
    }

    @discardableResult
    static func run(_ config: ProviderConfig, transport: (any HTTPTransport)?, marker: VisionMarker = .random()) async throws -> PictureGrid {
        let client: any ModelClient = config.service == .openAI ? try OpenAIResponsesClient(config: config, transport: transport)
            : try ServiceClient(config: config, transport: transport)
        return try await run(client, marker: marker, timeout: config.service.patience)
    }

    @discardableResult
    static func run(_ client: any ModelClient, marker: VisionMarker, timeout: TimeInterval = 60) async throws -> PictureGrid {
        let reply = try await collectText(client.stream(try request(marker)), timeout: timeout)
        guard let line = reply.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty && !$0.hasPrefix("```") }) else {
            throw ProviderError.visionCheckFailed("the reply was empty")
        }
        guard let point = click(in: line) else { throw ProviderError.visionCheckFailed("the reply was not a single click") }
        if marker.accepts(point) { return .pixels }
        // The picture is 400 high, so the two readings of a click never both hit.
        let scaled = CGPoint(x: point.x * CGFloat(marker.width) / 1000, y: point.y * CGFloat(marker.height) / 1000)
        guard marker.accepts(scaled) else { throw ProviderError.visionCheckFailed("the click missed the marker") }
        return .thousandths
    }

    static func request(_ marker: VisionMarker) throws -> CheckRequest {
        CheckRequest(text: "Current instruction:\n\(VisionMarker.task)\n\nTurn 1. Screenshot 1: \(marker.width) x \(marker.height) pixels.",
                     picture: try marker.jpeg())
    }

    /// The place in `click X Y "Label"`, or nil when the line is anything else.
    static func click(in line: String) -> CGPoint? {
        let parts = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
        guard line.count <= 2000, parts.count == 4, parts[0] == "click", let x = UInt32(parts[1]), let y = UInt32(parts[2]),
              let label = try? JSONDecoder().decode(String.self, from: Data(parts[3].utf8)), !label.isEmpty else { return nil }
        return CGPoint(x: Double(x), y: Double(y))
    }

    /// Reads a whole reply as text. Truncation and stream errors fail the read.
    static func collectText(_ stream: ModelStream, timeout: TimeInterval) async throws -> String {
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(timeout, 0.01) * 1_000_000_000))
            if !Task.isCancelled { stream.cancel() }
        }
        defer { watchdog.cancel() }
        var text = ""
        do {
            for try await event in stream.events {
                switch event {
                case .delta(let d): text += d
                case .named, .counted: break
                case .completed: return text
                case .truncated: throw ProviderError.visionCheckFailed("the reply was cut off")
                }
            }
        } catch ProviderError.cancelled where !Task.isCancelled {
            throw ProviderError.timeout
        }
        throw ProviderError.streamEnded
    }
}
