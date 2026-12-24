import Foundation
import Providers

public struct LiveOptions: Sendable {
    public var provider: ModelProvider = .openAI
    public var model = "gpt-6.1-terra"
    public var effort = "low"
    public var tier = "fast"
    public var coordinates: CoordinateSpace = .standard
    private var customBaseURL: String?
    public var baseURL: String {
        get { customBaseURL ?? provider.baseURLString }
        set { customBaseURL = newValue }
    }
    /// Wait after the last input before taking the next frame.
    public var settle = 120.0
    /// How many requests one task may take. Nil, the default for OpenAI, is no limit.
    public var maxTurns: Int?
    /// With a limit, a turn that writes a note gives the task one more, up to here: reading a long page takes a turn per screen.
    public var maxTurnsWithNotes = 80
    /// How recent a check of the screen must be after a wait, as checks a second.
    /// Slower than the capture on purpose: `LiveScreen` takes up to 30 pictures a second for the look after a click.
    public var fps = 10.0
    public var maxCommandsPerTurn = 6

    var usesInklingTools: Bool { provider.isLocal && model.lowercased() == ProviderConfig.inklingMiniModel }

    public var profile: LiveProfile {
        if usesInklingTools { return .local(coordinates: coordinates, inkling: true) }
        return LiveProfile.forProvider(provider, coordinates: coordinates)
    }

    public init(model: String? = nil) {
        if let model, !model.isEmpty { self.model = model }
    }

    public init(config: ProviderConfig) {
        self.init(model: config.model)
        provider = config.provider
        effort = config.effort.rawValue
        coordinates = config.coordinates
        let p = profile
        maxTurns = p.defaultMaxTurns
        maxCommandsPerTurn = p.maxCommandsPerTurn
    }
}

/// One URLSession for every request, so they share its open HTTP/2 connection. It refuses redirects:
/// a task's picture and words go to the configured host or nowhere.
enum LiveAPI {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    }()

    /// Ephemeral no-cookie, no-credential-store, redirect-refusing session with a 300 s timeout for local models.
    static let localSession: URLSession = URLSessionTransport.ephemeralSession(timeout: 300, direct: true)

    static func session(for provider: ModelProvider) -> URLSession {
        provider.requestTimeout > 60 ? localSession : session
    }

    /// Notes, earlier screens, history, new words and the current screen, in that order, as Responses messages.
    static func input(history: [[String: Any]], words: [String: Any]?, frame: LiveFrame, focus: String = "",
                      detail: FrameDetail? = nil, notes: String? = nil, earlier: [EarlierScreen] = []) -> [[String: Any]] {
        let size = frame.geometry.pixels
        var content: [[String: Any]] = [
            ["type": "input_text", "text": "Current screen, \(Int(size.width)) x \(Int(size.height)) pixels:" + focus],
            ["type": "input_image", "image_url": frame.dataURL, "detail": "high"]]
        if let detail {
            let region = detail.region
            content += [["type": "input_text", "text": "The part \(Int(region.minX)) \(Int(region.minY)) \(Int(region.width)) \(Int(region.height)) "
                            + "of that screen in full resolution, to read only. Coordinates in commands stay those of the whole screen:"],
                        ["type": "input_image", "image_url": detail.dataURL, "detail": "high"]]
        }
        let screen: [String: Any] = ["role": "user", "content": content]
        // First, right after the fixed instructions: it only grows, so most of it stays in the prompt cache.
        var memory: [[String: Any]] = notes.map { [["role": "user", "content": $0]] } ?? []
        if !earlier.isEmpty {
            memory.append(["role": "user", "content": earlier.enumerated().flatMap { index, screen -> [[String: Any]] in
                [["type": "input_text", "text": "Earlier screen \(index + 1) of \(earlier.count), oldest first"
                    + (screen.app.map { ", with \($0) in front" } ?? "") + ". Only to read: it is not the current screen."],
                 ["type": "input_image", "image_url": screen.dataURL, "detail": "high"]]
            }])
        }
        return memory + history + [words, screen].compactMap { $0 }
    }

    static func body(options: LiveOptions, history: [[String: Any]], words: [String: Any]?, frame: LiveFrame,
                     focus: String = "", detail: FrameDetail? = nil, notes: String? = nil, earlier: [EarlierScreen] = []) -> [String: Any] {
        var body: [String: Any] = ["model": options.model, "stream": true, "store": false, "instructions": LivePrompt.instructions,
                                   "input": input(history: history, words: words, frame: frame, focus: focus, detail: detail,
                                                  notes: notes, earlier: earlier),
                                   "reasoning": ["effort": options.effort]]
        // Check Model has already found out whether this host takes the tier for this model.
        if !TierMemory.isUnsupported(TierMemory.key(host: URL(string: options.baseURL)?.host, model: options.model)) {
            body["service_tier"] = options.tier
        }
        return body
    }

    static func request(options: LiveOptions, key: String, body: [String: Any]) throws -> URLRequest {
        guard let url = URL(string: options.baseURL + "/responses") else { throw CommandError(message: "bad base URL") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = options.provider.requestTimeout
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Builds a Chat Completions JSON body directly from per-turn state for local models.
    /// Sends only the current screenshot (no earlier screens or detail crop) and omits `reasoning`, `service_tier`, and `store`.
    /// Joins neighbouring messages of one role into one. Some chat templates accept only alternating user and
    /// assistant turns, and the instruction, the results of the last command and the screenshot are all from the user.
    static func mergedTurns(_ messages: [[String: Any]]) -> [[String: Any]] {
        func parts(_ content: Any?) -> [[String: Any]] {
            if let text = content as? String { return [["type": "text", "text": text]] }
            return content as? [[String: Any]] ?? []
        }
        var merged: [[String: Any]] = []
        for message in messages {
            if let last = merged.last, let role = message["role"] as? String, role != "system", last["role"] as? String == role {
                merged[merged.count - 1]["content"] = parts(last["content"]) + parts(message["content"])
            } else {
                merged.append(message)
            }
        }
        return merged
    }

    /// Tells the task so far as one text: what the user said and each command already run with its result, oldest first.
    /// A small model copies the numbers of its own earlier replies and clicks the same point again, so the commands are
    /// listed without their coordinates and the request carries no assistant turn.
    static func taskLog(_ history: [[String: Any]]) -> String {
        var lines: [String] = []
        var awaitsResult = false
        for item in history {
            let text = item["content"] as? String
                ?? (item["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
            guard !text.isEmpty else { continue }
            if item["role"] as? String == "assistant" {
                // Prose and unreadable commands never ran. Shown again, they would teach the model to write more of them.
                let ran = text.split(separator: "\n").map(String.init).filter { (try? Step(line: $0)) != nil }
                lines += ran.map { "You ran: " + withoutPoint($0) }
                awaitsResult = !ran.isEmpty
            } else if awaitsResult, text.hasPrefix("Results:\n") {
                let results = text.dropFirst("Results:\n".count).split(separator: "\n").map { line -> Substring in
                    // "#1 click: sent" reads as "click: sent": the number counts lines of a reply the model no longer sees.
                    guard line.hasPrefix("#"), let space = line.firstIndex(of: " "),
                          line[line.index(after: line.startIndex)..<space].allSatisfy(\.isNumber) else { return line }
                    return line[line.index(after: space)...]
                }
                lines[lines.count - 1] += " -> " + results.joined(separator: " ")
                awaitsResult = false
            } else {
                lines.append(text)
                awaitsResult = false
            }
        }
        return lines.joined(separator: "\n")
    }

    /// A command line without the point it acted on: "click 512 300 double" becomes "click double".
    static func withoutPoint(_ line: String) -> String {
        var words = line.split(separator: " ").map(String.init)
        guard let spec = CommandSpec.all.first(where: { $0.name == words.first }) else { return line }
        let points = spec.params.prefix { ["x", "y", "to_x", "to_y"].contains($0.name) }.count
        guard points > 0 else { return line }
        words.removeSubrange(1..<min(1 + points, words.count))
        return words.joined(separator: " ")
    }

    static func chatBody(options: LiveOptions, history: [[String: Any]], frame: LiveFrame, focus: String = "") -> [String: Any] {
        let profile = options.profile
        let size = frame.geometry.pixels
        let instructions = options.usesInklingTools
            ? Inkling.instructions(coordinates: profile.coordinates, size: size)
            : LivePrompt.localInstructions(coordinates: profile.coordinates, size: size)
        var messages: [[String: Any]] = [["role": "system", "content": instructions]]
        for item in profile.sendsTaskLog ? [["role": "user", "content": taskLog(history)]] : history {
            guard let role = item["role"] as? String else { continue }
            if let text = item["content"] as? String {
                if !text.isEmpty { messages.append(["role": role, "content": text]) }
            } else if let parts = item["content"] as? [[String: Any]] {
                let converted: [[String: Any]] = parts.compactMap { part in
                    switch part["type"] as? String {
                    case "input_text", "text":
                        return (part["text"] as? String).map { ["type": "text", "text": $0] }
                    case "input_image":
                        return (part["image_url"] as? String).map { ["type": "image_url", "image_url": ["url": $0]] }
                    case "image_url":
                        return part
                    default:
                        return nil
                    }
                }
                if !converted.isEmpty { messages.append(["role": role, "content": converted]) }
            }
        }
        // With 0 to 1000 coordinates the pixel size would only invite the model to mix the two units.
        let caption = profile.coordinates == .thousandths
            ? "Current screen:" : "Current screen, \(Int(size.width)) x \(Int(size.height)) pixels:"
        let screenParts: [[String: Any]] = [
            ["type": "text", "text": caption + focus],
            ["type": "image_url", "image_url": ["url": frame.dataURL]],
        ]
        messages.append(["role": "user", "content": screenParts])
        messages = mergedTurns(messages)
        var body: [String: Any] = [
            "model": options.model,
            "messages": messages,
            "stream": true,
            "temperature": 0,
            "max_tokens": ChatCompletionsParser.maxTokens,
            // Servers count thinking toward `max_tokens`, so an unlimited thought can use it all up before the command.
            // Without any thought some models explain in prose instead of answering with a command.
            "reasoning_effort": "low",
        ]
        if options.usesInklingTools {
            body["tools"] = Inkling.tools
            body["parallel_tool_calls"] = false
        }
        return body
    }

    /// The same request with another `reasoning_effort`, or without the field. Nil when that would change nothing or none was sent.
    static func with(reasoningEffort effort: String?, _ request: URLRequest) -> URLRequest? {
        guard let data = request.httpBody,
              var body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sent = body["reasoning_effort"] as? String, sent != effort else { return nil }
        body["reasoning_effort"] = effort
        guard let stripped = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = request
        request.httpBody = stripped
        return request
    }

    /// Builds a stateless streaming POST to the provider's Chat Completions endpoint without any `Authorization` header.
    static func chatRequest(options: LiveOptions, body: [String: Any]) throws -> URLRequest {
        try options.provider.validate()
        guard let url = options.provider.endpoint else {
            throw ProviderError.invalidConfig("The local server endpoint is not valid.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: options.provider.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        // Keep the tool schema prefix stable across turns for servers with a prompt cache.
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: options.usesInklingTools ? .sortedKeys : [])
        return request
    }

    /// A kept connection can have died unnoticed. Nothing was answered then, so asking once more is safe.
    static func stream(_ request: URLRequest, session: URLSession = session) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do { return try await session.bytes(for: request) } catch let error as URLError where error.code == .networkConnectionLost {
            return try await session.bytes(for: request)
        }
    }

    /// The first request of a run is much slower than later ones, so a throwaway one with a synthetic image
    /// takes that cost before the user asks for anything. Its answer is ignored.
    static func prime(_ request: URLRequest) async -> Double? {
        let start = nowMs()
        guard let (bytes, response) = try? await session.bytes(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        var first: Double?
        do {
            for try await line in bytes.lines where line.hasPrefix("data:") {
                if first == nil, line.contains("response.output_text.delta") { first = nowMs() - start }
            }
        } catch {}
        return first
    }

    /// Streams one Responses API reply and hands over each complete line as soon as its newline arrives.
    static func read(_ request: URLRequest, log: LiveRunLog?, session: URLSession = session, onFirst: @escaping @Sendable () -> Void,
                     onLine: (String) -> Void) async throws {
        var sent: [String: Any] = ["transport": "http", "chained": false, "body_bytes": request.httpBody?.count ?? 0]
        if let host = request.url?.host { sent["host"] = host }
        log?.write("request_sent", sent)
        let (bytes, response) = try await stream(request, session: session)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            do {
                for try await byte in bytes {
                    body.append(byte)
                    if body.count >= 65_536 { break }
                }
            } catch {} // the status alone says enough
            try Task.checkCancellation()
            throw ProviderError.from(status: status, headers: headers(response), body: body)
        }
        var reply = LiveReply()
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any] else { continue }
            if try reply.take(event, log: log, onFirst: onFirst, onLine: onLine) { return }
        }
        throw ProviderError.streamEnded
    }

    private static let maxChatOutputBytes = 256 * 1024

    /// Reads one Chat Completions reply. A model can think in circles until the reply is cut off. None of it was handed over
    /// then, so the same turn is asked once more without thinking before it fails.
    static func readChat(_ request: URLRequest, inklingTools: Bool = false, localAddress: String? = nil, log: LiveRunLog?,
                         session: URLSession = localSession, onFirst: @escaping @Sendable () -> Void,
                         onLine: (String) -> Void) async throws {
        do {
            try await readChatOnce(request, inklingTools: inklingTools, localAddress: localAddress, log: log,
                                   session: session, onFirst: onFirst, onLine: onLine)
        } catch ProviderError.invalidResponse(cutOff) {
            guard let brief = with(reasoningEffort: "none", request) else { throw ProviderError.invalidResponse(cutOff) }
            try Task.checkCancellation()
            try await readChatOnce(brief, inklingTools: inklingTools, localAddress: localAddress, log: log,
                                   session: session, onFirst: onFirst, onLine: onLine)
        }
    }

    private static let cutOff = "The reply was cut off."

    /// Delivers a complete reply as text lines or one validated function call in command syntax.
    /// A request refused as invalid (400 or 422) is sent once more without `reasoning_effort`; nothing was answered then.
    /// Truncation (`finish_reason == "length"`), HTTP errors, refused connections, and early EOF throw `ProviderError`.
    private static func readChatOnce(_ request: URLRequest, inklingTools: Bool, localAddress: String?, log: LiveRunLog?,
                                     session: URLSession, onFirst: @escaping @Sendable () -> Void,
                                     onLine: (String) -> Void) async throws {
        var sent: [String: Any] = ["transport": "http", "chained": false, "body_bytes": request.httpBody?.count ?? 0]
        if let host = request.url?.host { sent["host"] = host }
        log?.write("request_sent", sent)

        let bytes: URLSession.AsyncBytes, response: URLResponse
        do {
            (bytes, response) = try await stream(request, session: session)
        } catch {
            throw ProviderError.from(error, cancelled: Task.isCancelled, localAddress: localAddress)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 400 || status == 422, let plain = with(reasoningEffort: nil, request) {
            try Task.checkCancellation()
            return try await readChatOnce(plain, inklingTools: inklingTools, localAddress: localAddress, log: log,
                                          session: session, onFirst: onFirst, onLine: onLine)
        }
        guard status == 200 else {
            var body = Data()
            do {
                for try await byte in bytes {
                    body.append(byte)
                    if body.count >= 65_536 { break }
                }
            } catch {}
            try Task.checkCancellation()
            throw ProviderError.from(status: status, headers: headers(response), body: body)
        }

        var parser = ChatCompletionsParser(expectsToolCall: inklingTools)
        var toolName = "", arguments = ""
        var assembler = LiveLineAssembler()
        var lines: [String] = []
        var hasOutput = false
        var totalBytes = 0
        var finishReason: String?
        var usage: ChatTokenUsage?

        /// Lines of a reply that is cut off must not be mixed with those of the next one, so they wait for the end.
        func finish() throws {
            if finishReason == "length" { throw ProviderError.invalidResponse(cutOff) }
            try Task.checkCancellation()
            if inklingTools {
                guard finishReason == "tool_calls" else { throw Inkling.invalidCall }
                onLine(try Inkling.line(name: toolName, arguments: arguments))
            } else {
                (lines + assembler.flush()).forEach(onLine)
            }
            log?.write("response_done", Self.chatTokenFields(usage))
        }

        func countOutput(_ bytes: Int) throws {
            totalBytes += bytes
            guard totalBytes <= Self.maxChatOutputBytes else {
                throw ProviderError.invalidResponse("The reply was too long.")
            }
            if !hasOutput, totalBytes > 0 {
                log?.write("first_output")
                onFirst()
                hasOutput = true
            }
        }

        func handle(_ events: [ChatCompletionsParser.Event]) throws -> Bool {
            for event in events {
                switch event {
                case .delta(let text):
                    if inklingTools {
                        guard text.allSatisfy(\.isWhitespace) else { throw Inkling.invalidCall }
                        continue
                    }
                    try countOutput(text.utf8.count)
                    lines += assembler.push(text)
                case .toolDelta(let name, let fragment):
                    guard finishReason == nil else { throw Inkling.invalidCall }
                    try countOutput(name.utf8.count + fragment.utf8.count)
                    toolName += name
                    arguments += fragment
                case .finished(let reason):
                    if inklingTools, finishReason != nil { throw Inkling.invalidCall }
                    finishReason = reason
                case .usage(let counts):
                    usage = counts
                case .done:
                    try finish()
                    return true
                }
            }
            return false
        }

        var chunk = Data()
        chunk.reserveCapacity(4096)
        do {
            for try await byte in bytes {
                chunk.append(byte)
                if byte == 0x0A || chunk.count >= 16_384 {
                    if try handle(try parser.feed(chunk)) { return }
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty {
                if try handle(try parser.feed(chunk)) { return }
            }
            if try handle(try parser.finish()) { return }
        } catch {
            throw ProviderError.from(error, cancelled: Task.isCancelled)
        }
        try Task.checkCancellation()
        guard finishReason != nil else { throw ProviderError.streamEnded }
        try finish()
    }

    private static func chatTokenFields(_ usage: ChatTokenUsage?) -> [String: Any] {
        ["input_tokens": usage?.inputTokens, "output_tokens": usage?.outputTokens].compactMapValues { $0 }
    }

    private static func headers(_ response: URLResponse) -> [String: String] {
        let retry = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "retry-after")
        return retry.map { ["retry-after": $0] } ?? [:]
    }
}

/// Follows the events of one reply, whichever connection brings them.
struct LiveReply {
    private var assembler = LiveLineAssembler()
    /// Some of the text is here, so the request must not be sent again.
    private(set) var hasOutput = false
    private(set) var lines = 0
    private(set) var id: String?
    /// The message and the part of it that the latest text belongs to, and whether the server called it complete.
    private var source: (item: String?, part: Int?), isWhole = false

    /// True when the reply is complete. Throws when it failed or was cut off.
    mutating func take(_ event: [String: Any], log: LiveRunLog?, onFirst: () -> Void, onLine: (String) -> Void) throws -> Bool {
        let response = event["response"] as? [String: Any]
        func hand(_ complete: [String]) {
            lines += complete.count
            complete.forEach(onLine)
        }
        switch event["type"] as? String {
        case "response.created": log?.write("request_accepted")
        case "response.output_text.delta":
            let next = (item: event["item_id"] as? String, part: event["content_index"] as? Int)
            if next != source {
                // The rest of a line never comes from another message: half a command must not be completed by accident.
                let rest = assembler.flush()
                guard rest.isEmpty || isWhole else { throw ProviderError.invalidResponse("text") }
                hand(rest)
            }
            (source, isWhole) = (next, false)
            if !hasOutput {
                log?.write("first_output")
                onFirst()
                hasOutput = true
            }
            hand(assembler.push(event["delta"] as? String ?? ""))
        case "response.output_item.done":
            guard let item = event["item"] as? [String: Any], item["type"] as? String == "message" else { break }
            if item["status"] as? String == "incomplete" { throw ProviderError.streamEnded }
            isWhole = item["status"] as? String == "completed" && item["id"] as? String == source.item
        case "response.completed":
            hand(assembler.flush())
            id = response?["id"] as? String
            var fields = tokenFields(response)
            fields["tier"] = response?["service_tier"] as? String
            fields["effort"] = (response?["reasoning"] as? [String: Any])?["effort"] as? String
            log?.write("response_done", fields)
            return true
        case "response.failed", "response.incomplete", "error":
            let error = (response?["error"] ?? event["error"]) as? [String: Any]
            throw OpenAIResponsesClient.failure(
                code: error?["code"] as? String ?? error?["type"] as? String ?? event["code"] as? String)
        default: break
        }
        return false
    }
}

/// Reads the whole reply of a local model. Many are trained to call tools and slip back into that form, or put brackets around
/// a point, although the prompt asks for a plain line. What such a reply says beyond doubt becomes that plain line; it then
/// passes the same parser and checks as any other. Nothing is guessed: a missing, extra or unclear value is refused.
enum LocalReply {
    static func lines(_ raw: [String]) -> [String] {
        let text = withoutThinking(raw.joined(separator: "\n"))
        guard text.contains("<tool_call>") else {
            return text.split(separator: "\n").map { plainClick(String($0)) }
        }
        // An unreadable call is refused as a whole, so that no line of its values can run as a command.
        return [toolCall(text) ?? "<tool_call>"]
    }

    /// Some servers put a model's thinking into the reply text, and a line in there that reads like a command must never run.
    /// The opening tag can be missing, because it was part of the prompt: everything before the last closing tag is thinking.
    static func withoutThinking(_ text: String) -> String {
        let answer = text.range(of: "</think>", options: .backwards).map { text[$0.upperBound...] } ?? text[...]
        return String(answer.range(of: "<think>").map { answer[..<$0.lowerBound] } ?? answer)
    }

    /// The command line of a reply with exactly one call and no command beside it, such as
    /// `<tool_call><function=click><parameter=point>[500, 986]</parameter></function></tool_call>`.
    static func toolCall(_ text: String) -> String? {
        let parts = text.components(separatedBy: "<tool_call>")
        guard parts.count == 2 else { return nil }
        let call = parts[1].components(separatedBy: "</tool_call>")
        let around = [parts[0]] + call.dropFirst()
        guard !around.contains(where: { $0.split(separator: "\n").contains { (try? Step(line: plainClick(String($0)))) != nil } }),
              let head = call[0].prefixMatch(of: #/\s*<function[=\s]\s*([a-z_]+)/#), call[0].matches(of: #/<function/#).count == 1 else { return nil }
        let name = String(head.1), rest = call[0][head.range.upperBound...]
        guard LiveProfile.localCommands.contains(name) else { return nil }
        let values = rest.matches(of: #/(?s)<parameter=([^>]*)>\n?(.*?)\n?</parameter>/#).map { (name: String($0.1), value: String($0.2)) }
        // The whole line as one value: <function=click><parameter=command>click 559 94</parameter>
        if values.count == 1, values[0].name == "command", values[0].value.hasPrefix(name) {
            return values[0].value.contains("\n") ? nil : plainClick(values[0].value)
        }
        switch name {
        case "click":
            return click(rest, values)
        case "done", "cancel_current_task":
            return name
        case "finish":
            return values.isEmpty ? nil : "finish " + values.map(\.value).joined(separator: " ").replacingOccurrences(of: "\n", with: " ")
        default:
            guard values.count == 1 else { return nil }
            return "\(name) " + values[0].value.replacingOccurrences(of: "\n", with: "\\n")
        }
    }

    private static func click(_ rest: Substring, _ values: [(name: String, value: String)]) -> String? {
        func numbers(_ text: some StringProtocol) -> [String] {
            String(text).matches(of: #/[\w.\-]+/#).map { String($0.0) }.filter { $0.contains(where: \.isNumber) }
        }
        let all = numbers(rest)
        guard all.count == 2, all.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        let point: [String]
        if let x = values.first(where: { $0.name == "x" }), let y = values.first(where: { $0.name == "y" }) {
            // In whichever order they were written.
            point = numbers(x.value) + numbers(y.value)
            guard numbers(x.value).count == 1, point.count == 2 else { return nil }
        } else {
            // Both in one place: one value, right after the command, or one as the name of the other. Two numbers from
            // different values need not be a point.
            guard values.filter({ !numbers($0.name + " " + $0.value).isEmpty }).count <= 1 else { return nil }
            point = all
        }
        var line = ["click"] + point
        for (name, value) in values where numbers(name + " " + value).isEmpty {
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if ["left", "right", "double"].contains(value) {
                line.append(value)
            } else if ["kind", "button", "type", "click_type"].contains(name) { return nil }
        }
        // Two kinds are one value too many for the parser.
        return line.joined(separator: " ")
    }

    /// "click <389, 640>", "click(389, 640)" or "click 389 640 [left]" without the brackets, and without a label such as
    /// "action:" in front. Only a click with exactly two whole numbers, and at most a click kind, is rewritten. Every other
    /// line stays as it is, so typed text keeps its brackets.
    static func plainClick(_ line: String) -> String {
        let pattern = #/(?:[:>*\-\s]|[Aa]ction:|[Cc]ommand:)*click\s*[<(\[]?\s*(\d+)\s*(?:[>)\]]\s*,?|,|\s)\s*[<(\[]?\s*(\d+)\s*[>)\]]?(?:\s+[<(\[]?(left|right|double)[>)\]]?)?\s*/#
        guard let match = line.wholeMatch(of: pattern) else { return line }
        return (["click", match.1, match.2] + (match.3.map { [$0] } ?? [])).joined(separator: " ")
    }
}
