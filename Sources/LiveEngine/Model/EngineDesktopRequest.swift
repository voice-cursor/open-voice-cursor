import Foundation
import LiveExecution
import Providers

/// Wire format for the desktop preview. Session memory stays local and is bounded by the host.
nonisolated internal struct EngineDesktopRequest: Sendable {
    internal struct Screen: Sendable {
        internal let id: Int
        internal let bounds: [Int]
        internal let shown: Bool
        internal let pointer: Bool
    }

    internal struct Thumbnail: Sendable {
        internal let number: Int
        internal let jpeg: Data
    }

    /// What the host knows besides the picture, as labeled lines.
    internal struct Context: Sendable {
        internal var request: String
        internal var task: String?
        internal let prior: [String]
        internal let results: [String]
        internal let notes: [String]
        internal let width: Int
        internal let height: Int
        /// Whether an answer is also spoken.
        internal var aloud = false
        internal var speaking: Bool?
        internal var silentMs: Int?
        internal var provisional: Bool?
        internal var previousFragment: String?
        internal var preferences: String?
        internal var languages: [String] = []
        internal var displays: [Screen]?
        internal var held = "none"
        internal var pointer: [Int]?
        internal var focus: String?
        internal var selection: String?
        internal var frameTime: Double?
        internal var roundTrip: Double?
        internal var paused: [String] = []
        internal var recall: [Int] = []
        internal var saveFolder: URL?
        internal var reminders: [EngineReminder] = []

        internal var text: String {
            var lines = ["Request (speech recognizer, oldest first):", request.isEmpty ? "(nothing yet)" : request]
            if let speaking { lines.append("Speaking: " + (speaking ? "yes" : "no")) }
            if let silentMs { lines.append("Quiet for: \(silentMs) ms") }
            if let provisional { lines.append("Provisional: " + (provisional ? "yes" : "no")) }
            if let previousFragment { lines.append("Earlier part of the sentence: " + previousFragment) }
            lines.append("Languages the user speaks: " + languages.joined(separator: ", "))
            lines.append("Answers read aloud: " + (aloud ? "yes" : "no"))
            if let task { lines.append("Task: " + task) }
            if !notes.isEmpty {
                lines.append("Task notes:")
                lines += notes.enumerated().map { "\($0.offset + 1). \($0.element)" }
            }
            if !paused.isEmpty { lines.append("Paused tasks: " + paused.joined(separator: "; ")) }
            lines.append("Confirmed commands:")
            lines += results.isEmpty ? ["(none)"] : results
            if !prior.isEmpty {
                lines.append("Earlier in this session:")
                lines += prior
            }
            if !reminders.isEmpty {
                lines.append("News of coding agents the user was shown (oldest first):")
                lines += reminders.map { $0.line() }
            }
            if !recall.isEmpty { lines.append("Recall: " + recall.map(String.init).joined(separator: ", ")) }
            lines.append("User's custom instructions: " + (preferences ?? "(none)"))
            if let saveFolder { lines.append("Default save folder: " + saveFolder.path) }
            lines += Self.clock()
            if let frameTime { lines.append("Frame time: " + EngineClock.text(frameTime)) }
            if let roundTrip { lines.append("Round-trip time: " + EngineClock.text(roundTrip)) }
            lines.append("Held modifiers: " + held)
            lines.append("Picture: \(width)x\(height) pixels")
            if let pointer { lines.append("Pointer: \(pointer[0]),\(pointer[1])") }
            if let displays {
                lines.append("Display IDs in thumbnail order (left,top,right,bottom in desktop points): "
                             + displays.map { screen in
                                 let flags = (screen.shown ? " shown" : "") + (screen.pointer ? " pointer" : "")
                                 return "\(screen.id) (" + screen.bounds.map(String.init).joined(separator: ",")
                                     + ")" + flags
                             }.joined(separator: "; "))
            }
            if let focus { lines.append("The focused UI element is " + focus) }
            if let selection {
                lines.append("Note: Pay special attention to the content selected by the user. If the user asks a "
                             + "question or refers to the content they are looking at on-screen, they might be "
                             + "referring to the selected content (but they might be referring to something else "
                             + "that's visible, too).")
                lines.append("Selected text: ```" + selection + "```")
            }
            return lines.joined(separator: "\n")
        }

        private static func clock() -> [String] {
            let date = DateFormatter()
            date.locale = Locale(identifier: "en_US_POSIX")
            date.dateFormat = "EEEE, yyyy-MM-dd"
            let time = DateFormatter()
            time.locale = Locale(identifier: "en_US_POSIX")
            time.dateFormat = "HH:mm:ss ZZZZ"
            return ["Date: " + date.string(from: .now), "Time: " + time.string(from: .now),
                    "Monotonic time: " + EngineClock.text(EngineClock.now)]
        }
    }

    internal let context: Context
    internal let overview: Data?
    internal let options: Options

    internal struct Options: Sendable {
        internal var model: String
        internal var instructions = EngineInstructions.base
        /// Which question of the session this is.
        internal var round = 0
        internal var purpose: DesktopStreams.Purpose = .execution
        internal var previous: String?
        internal var tier: String?
        internal var reference: Data?
        internal var recalledText: String?
        internal var detail: Data?
        internal var thumbnails: [Thumbnail] = []
        /// The session so far, oldest first. Sent when the connection does not hold it already.
        internal var earlier: [EngineExchange] = []
        /// How much the model thinks before it replies. Its thinking stays in the session it continues.
        internal var effort = "low"
    }

    internal func encoded(for branch: ResponseBranch) throws -> String {
        try Payload(context: context, overview: overview, options: options).encoded(for: branch)
    }

    /// The whole conversation, for a service that keeps nothing. Only the last `earlierPictures` of the session go along.
    internal func turns(earlierPictures: Int?) -> [ModelTurn] {
        var options = options
        if let earlierPictures {
            let shown = options.earlier.indices.filter { options.earlier[$0].picture != nil }
            for index in shown.dropLast(earlierPictures) { options.earlier[index].picture = nil }
        }
        return Self.turns(context: context, overview: overview, options: options)
    }

    /// The session so far, as it happened: each request with the picture seen then, the reply to
    /// it, and, at the head of the next message, what the host reported after that reply.
    private static func turns(context: Context, overview: Data?, options: Options) -> [ModelTurn] {
        var turns = [ModelTurn]()
        var reported: [String]?
        for exchange in options.earlier {
            var lead = "Request (speech recognizer, oldest first):\n" + exchange.request
            if let reported { lead += "\nConfirmed commands:\n" + reported.joined(separator: "\n") }
            var parts = [ModelTurn.Part.text(lead)]
            if let picture = exchange.picture { parts += [.text("Picture then"), .picture(picture, isFine: true)] }
            turns.append(ModelTurn(parts: parts))
            turns.append(ModelTurn(role: .assistant, parts: [.text(exchange.reply)]))
            reported = exchange.results
        }
        var parts = [ModelTurn.Part.text(context.text)]
        if let recalled = options.recalledText { parts.append(.text("Earlier exchange: " + recalled)) }
        if let overview {
            if let reference = options.reference, reference != overview {
                parts += [.text("Earlier view"), .picture(reference, isFine: true)]
            }
            parts += [.text("Current picture"), .picture(overview, isFine: true)]
            if let detail = options.detail { parts += [.text("Magnified region"), .picture(detail, isFine: true)] }
            for item in options.thumbnails {
                parts += [.text("Display \(item.number), thumbnail"), .picture(item.jpeg, isFine: false)]
            }
        }
        return turns + [ModelTurn(parts: parts)]
    }

    /// The instructions alone. The model writes nothing in return; the next request goes on from there.
    internal static func warmUp(_ settings: EngineSettings) throws -> String {
        var body: [String: Any] = ["type": "response.create", "model": settings.model, "store": false, "generate": false,
                                   "reasoning": ["effort": settings.effort], "instructions": EngineInstructions.text(settings), "input": [Any]()]
        if settings.fastTier { body["service_tier"] = "fast" }
        return String(decoding: try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes, .sortedKeys]), as: UTF8.self)
    }

    private struct Part: Encodable {
        internal let type: String
        internal var text: String?
        internal var imageUrl: String?
        internal var detail: String?

        internal static func image(_ jpeg: Data, detail: String = "high") -> Part {
            Part(type: "input_image", imageUrl: "data:image/jpeg;base64," + jpeg.base64EncodedString(), detail: detail)
        }
    }

    private struct Message: Encodable {
        internal var role = "user"
        internal let content: [Part]
    }
}

extension EngineDesktopRequest {
    nonisolated private struct Payload: Encodable {
        private let type = "response.create"
        private let model: String
        private let store = false
        private let reasoning: [String: String]
        private let serviceTier: String?
        private let previousResponseId: String?
        internal let input: [Message]
        private let instructions: String

        internal init(context: Context, overview: Data?, options: Options) throws {
            model = options.model
            reasoning = ["effort": options.effort]
            instructions = options.instructions
            previousResponseId = options.previous
            serviceTier = options.tier
            input = EngineDesktopRequest.turns(context: context, overview: overview, options: options).map { turn in
                Message(role: turn.role.rawValue, content: turn.parts.map { part in
                    switch part {
                    case .text(let text): Part(type: turn.role == .user ? "input_text" : "output_text", text: text)
                    case .picture(let jpeg, let isFine): .image(jpeg, detail: isFine ? "high" : "low")
                    }
                })
            }
        }

        internal func encoded(for branch: ResponseBranch) throws -> String {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
            guard let text = String(bytes: try encoder.encode(self), encoding: .utf8) else {
                throw CocoaError(.coderInvalidValue)
            }
            return try branch.wrap(text)
        }
    }
}
