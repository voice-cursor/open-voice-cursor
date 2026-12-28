import Foundation

// MARK: Other services

enum VoiceFrame: Sendable, Equatable { case text(String), sound(Data) }

/// One connection to a service. Replaceable in tests.
protocol VoiceWire: Sendable {
    func send(_ frame: VoiceFrame) async throws
    func receive() async throws -> String
    /// Returns once the other side has answered.
    func reach() async throws
    func close()
}

/// How a service wants to be spoken to over its socket.
protocol VoiceDialect: Sendable {
    func request() throws -> URLRequest
    /// Sent as soon as the connection is there.
    var opening: [VoiceFrame] { get }
    /// Whether the service says that it is ready. Without it, being reached is enough.
    var saysReady: Bool { get }
    func begin() -> [VoiceFrame]
    func sound(_ samples: Data) -> [VoiceFrame]
    func end() -> [VoiceFrame]
    /// Keeps a silent connection open, and how often. Without it a connection that ends in silence is replaced with the next words.
    var idle: (frame: VoiceFrame, every: Duration)? { get }
    /// The age at which a connection is replaced between two utterances.
    var lifetime: Duration { get }
    /// After the final words of an ended utterance, how long to wait for more of them.
    var linger: Duration { get }
    /// Without an answer for this long after the end of an utterance, there is none.
    var patience: Duration { get }
    /// The end of an utterance is always answered, so silence means the connection is dead.
    var alwaysAnswers: Bool { get }
    func read(_ message: String) throws -> [VoiceNews]
}

enum VoiceNews: Equatable {
    case ready
    /// What the service takes the words not yet final for. `at` is the second of sound they were said at, where the service says so.
    case maybe(String, at: Double?)
    case sure(String, at: Double?)
    /// The utterance has all its words.
    case done(at: Double?)
    /// The connection will not last.
    case leaving
}

extension VoiceDialect {
    var idle: (frame: VoiceFrame, every: Duration)? { nil }
    var lifetime: Duration { .seconds(3_600) }
    var linger: Duration { .milliseconds(400) }
    var patience: Duration { .seconds(3) }
    var alwaysAnswers: Bool { false }
}

/// Puts two stretches of a transcript together. Languages written without spaces get none.
func joined(_ first: String, _ second: String) -> String {
    let first = first.trimmingCharacters(in: .whitespacesAndNewlines), second = second.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let end = first.unicodeScalars.last, let start = second.unicodeScalars.first else { return first + second }
    func isSpaced(_ scalar: Unicode.Scalar) -> Bool { !(0x2E80...0x9FFF ~= scalar.value || 0xF900...0xFAFF ~= scalar.value || 0xFF00...0xFFEF ~= scalar.value) }
    return first + (isSpaced(end) || isSpaced(start) ? " " : "") + second
}
