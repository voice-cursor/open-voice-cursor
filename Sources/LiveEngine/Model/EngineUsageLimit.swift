import Foundation

/// A direct API project has no ChatGPT plan meter. Only an explicit account denial ends sharing.
nonisolated internal enum EngineUsageLimit: Error {
    case exhausted

    private struct Issue: Decodable {
        internal let code: String?
        internal let type: String?
        internal var isTerminal: Bool {
            switch code ?? type {
            case "insufficient_quota", "billing_hard_limit_reached", "usage_limit_reached": true
            default: false
            }
        }
    }

    private struct Details: Decodable {
        internal let error: Issue?
        internal let statusDetails: Status?
    }

    private struct Status: Decodable {
        internal let error: Issue?
    }

    private struct Event: Decodable {
        internal let type: String
        internal let error: Issue?
        internal let response: Details?
    }

    internal static func check(_ message: String) throws {
        guard message.contains("quota") || message.contains("limit_reached") else { return }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let event = try? decoder.decode(Event.self, from: Data(message.utf8)),
              ["error", "response.failed", "response.done"].contains(event.type) else { return }
        let reason = event.error ?? event.response?.error ?? event.response?.statusDetails?.error
        if reason?.isTerminal == true { throw Self.exhausted }
    }
}
