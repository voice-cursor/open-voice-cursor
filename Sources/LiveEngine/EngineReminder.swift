import Foundation

/// A coding agent's news that the user was shown, so that "tell it to go on" can be understood.
nonisolated public struct EngineReminder: Sendable, Equatable {
    public let ref: String, title: String, news: String, at: Date

    public init(ref: String, title: String, news: String, at: Date) { (self.ref, self.title, self.news, self.at) = (ref, title, news, at) }

    func line(now: Date = Date()) -> String { "\(ref) “\(title)” \(news), \(max(0, Int(now.timeIntervalSince(at)))) s ago" }
}
