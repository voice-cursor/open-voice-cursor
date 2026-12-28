import CoreGraphics
import Foundation
import OpenVoiceCursorCore

public enum ProviderFactory {
    /// Asks the model for one click on a synthetic picture with a marker at a random place and
    /// checks the syntax and coordinates of the answer. A model that cannot see fails here instead
    /// of clicking blindly later. This is a connection check, not a benchmark.
    @discardableResult
    public static func checkVision(_ config: ProviderConfig) async throws -> PictureGrid {
        try await checkVision(config, transport: nil)
    }

    @discardableResult
    static func checkVision(_ config: ProviderConfig, transport: (any HTTPTransport)?,
                            marker: VisionMarker = .random()) async throws -> PictureGrid {
        let client: any ModelClient = config.service == .openAI ? try OpenAIResponsesClient(config: config, transport: transport)
            : try ServiceClient(config: config, transport: transport)
        return try await checkVision(client: client, marker: marker, timeout: config.service.patience)
    }

    @discardableResult
    static func checkVision(client: any ModelClient, marker: VisionMarker, timeout: TimeInterval = 60) async throws -> PictureGrid {
        let request = marker.request()
        let stream = client.stream(request)
        let reply = try await collectText(stream, timeout: timeout)
        guard let line = reply.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty && !$0.hasPrefix("```") }) else {
            throw ProviderError.visionCheckFailed("the reply was empty")
        }
        switch CommandParser.parse(line) {
        case .failure:
            throw ProviderError.visionCheckFailed("the reply was not a valid command")
        case .success(let command):
            guard case let .click(point, count, _) = command, count == 1 else {
                throw ProviderError.visionCheckFailed("the reply was not a single click")
            }
            if marker.accepts(point) { return .pixels }
            // The picture is 400 high, so the two readings of a click never both hit.
            let scaled = CGPoint(x: point.x * CGFloat(marker.width) / 1000, y: point.y * CGFloat(marker.height) / 1000)
            guard marker.accepts(scaled) else { throw ProviderError.visionCheckFailed("the click missed the marker") }
            return .thousandths
        }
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

/// A synthetic test picture: white background, one red square with a black border.
public struct VisionMarker: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let center: CGPoint
    public let side: Int

    public init(width: Int = 640, height: Int = 400, center: CGPoint, side: Int = 36) {
        self.width = width
        self.height = height
        self.center = center
        self.side = side
    }

    public static func random(width: Int = 640, height: Int = 400, side: Int = 36) -> VisionMarker {
        let margin = side
        let x = Int.random(in: margin...(width - margin))
        let y = Int.random(in: margin...(height - margin))
        return VisionMarker(width: width, height: height, center: CGPoint(x: x, y: y), side: side)
    }

    public static let task = "Click the center of the red square."

    /// Clicks within the square plus a small margin pass.
    public func accepts(_ point: CGPoint) -> Bool {
        let reach = CGFloat(side) / 2 + 8
        return abs(point.x - center.x) <= reach && abs(point.y - center.y) <= reach
    }

    public func frame(id: Int = 1) -> Frame {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let half = side / 2
        let x0 = Int(center.x) - half, y0 = Int(center.y) - half
        for y in max(0, y0)..<min(height, y0 + side) {
            for x in max(0, x0)..<min(width, x0 + side) {
                let border = x - x0 < 3 || y - y0 < 3 || x0 + side - 1 - x < 3 || y0 + side - 1 - y < 3
                let i = (y * width + x) * 4
                // BGRA
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = border ? 0 : 230
                pixels[i + 3] = 255
            }
        }
        return Frame(id: id, width: width, height: height, pixels: pixels, capturedAt: labNow())
    }

    public func request() -> TurnRequest {
        let scene = DesktopScene(windows: [], focus: Focus(app: "dev.open-voice-cursor.visioncheck", windowID: nil))
        return TurnRequest(turn: 1, instructions: [Self.task], results: [],
                           observation: Observation(frame: frame(), scene: scene))
    }
}
