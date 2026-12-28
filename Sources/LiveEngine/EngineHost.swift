import AppKit
import Foundation
import LiveExecution
import os
import Providers

/// What the user can change about how a session works. A running session reads it for its next request and input.
nonisolated public struct EngineSettings: Sendable, Equatable {
    /// How long the hands rest between two inputs.
    public enum Pace: String, CaseIterable, Sendable {
        case slow, normal, fast
        var interval: Swift.Duration {
            switch self {
            case .slow: .milliseconds(350)
            case .normal: .milliseconds(90)
            case .fast: .zero
            }
        }
    }

    /// A key by its place on the keyboard, with its modifiers.
    public struct Chord: Sendable, Equatable {
        let code: CGKeyCode
        let flags: UInt64
        private static let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

        public init(code: CGKeyCode, flags: CGEventFlags) {
            (self.code, self.flags) = (code, flags.intersection(Self.modifiers).rawValue)
        }
    }

    /// In UTF-8 bytes.
    public static let instructionLimit = 32_768

    public var model: String
    public var effort: String
    /// Asks for the faster service tier; a model or account that has none falls back by itself.
    public var fastTier = true
    public var pace = Pace.fast
    /// The user's own standing words to the model.
    public var instructions = ""
    /// Answers and questions are also spoken while the microphone is on.
    public var readAloud = false
    /// The app's own global shortcut. The model never presses it.
    public var ownShortcut: Chord?
    /// English names of the languages the user speaks.
    public var languages: [String] = []
    /// Where files go when the user names no place.
    public var saveFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Open Voice Cursor", isDirectory: true)

    public init(model: String, effort: String) { (self.model, self.effort) = (model, effort) }
}

nonisolated enum EngineLog {
    /// Codes and timings only, never task content.
    static let log = Logger(subsystem: "io.github.withalignai.openvoicecursor", category: "engine")
}

/// Where the content of a session goes while the user has recording turned on. Nothing is kept otherwise.
@MainActor
public protocol EngineTraceSink: AnyObject {
    var isOn: Bool { get }
    func record(_ kind: String, _ fields: [String: String])
    /// Returns the file name the picture was kept under.
    func picture(_ jpeg: Data) -> String
}

@MainActor
enum EngineTrace {
    static weak var sink: (any EngineTraceSink)?
    static var enabled: Bool { sink?.isOn == true }

    static func record(_ kind: String, _ fields: @autoclosure () -> [String: String] = [:]) {
        guard enabled else { return }
        sink?.record(kind, fields())
    }

    static func picture(_ jpeg: Data?) -> String {
        guard enabled, let jpeg else { return "" }
        return sink?.picture(jpeg) ?? ""
    }
}

/// The user's own access to the service that runs the model, and to the voice that reads answers aloud. A key goes nowhere but
/// into the header of the requests to its own service.
@MainActor
final class EngineProvider {
    enum Failure: Error { case unavailable, rejected, malformed }

    private static let endpoint = URL(string: "wss://api.openai.com/v1/responses")!
    private let config: ProviderConfig
    var service: ModelService { config.service }
    /// An OpenAI key, where OpenAI reads the answers.
    private let voiceKey: String?
    /// A redirect would take the key along, so none is followed.
    private let client = URLSession(configuration: .ephemeral, delegate: RedirectBlocker(), delegateQueue: nil)
    private(set) var isCurrent = true

    init(_ config: ProviderConfig, voiceKey: String? = nil) { (self.config, self.voiceKey) = (config, voiceKey) }

    nonisolated deinit {}

    /// The way to the model that suits its service.
    func open() throws -> any EngineLink {
        guard isCurrent else { throw Failure.unavailable }
        return config.service.keepsSession ? EngineDesktopSocket(try connect()) : try EngineServiceLink(config)
    }

    func connect() throws -> URLSessionWebSocketTask {
        guard isCurrent else { throw Failure.unavailable }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 20)
        request.setValue("Bearer " + (config.apiKey ?? ""), forHTTPHeaderField: "Authorization")
        let socket = client.webSocketTask(with: request)
        socket.maximumMessageSize = 8_388_608
        socket.resume()
        Self.keepOpen(socket)
        return socket
    }

    /// A connection nothing goes over is closed after a minute or two, and the next request would wait for a new one.
    private static func keepOpen(_ socket: URLSessionWebSocketTask) {
        Task { [weak socket] in
            while true {
                try? await Task.sleep(for: .seconds(20))
                guard let socket, socket.state == .running else { return }
                socket.sendPing { _ in }
            }
        }
    }

    /// The words as 24 kHz mono 16-bit speech, in pieces of a tenth of a second.
    func speech(_ text: String) -> AsyncThrowingStream<Data, Error> {
        let client = client, request = Self.speechRequest(text, key: voiceKey ?? "")
        return AsyncThrowingStream { continuation in
            let load = Task.detached {
                do {
                    let (bytes, response) = try await client.bytes(for: request)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.rejected }
                    var piece = Data()
                    for try await byte in bytes {
                        piece.append(byte)
                        guard piece.count == 4_800 else { continue }
                        continuation.yield(piece)
                        piece = Data()
                    }
                    if piece.count >= 2 { continuation.yield(piece.prefix(piece.count / 2 * 2)) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in load.cancel() }
        }
    }

    /// At most the first 2,000 characters are spoken; all of them are on the screen.
    static func speechRequest(_ text: String, key: String) -> URLRequest {
        let words = String(String.UnicodeScalarView(text.unicodeScalars.prefix(2_000)))
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/speech")!, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONEncoder().encode(["model": "gpt-4o-mini-tts", "voice": "alloy", "input": words, "response_format": "pcm"])
        return request
    }

    func close() {
        isCurrent = false
        client.invalidateAndCancel()
    }

    /// Opens nothing more. What is open stays open.
    func finish() {
        isCurrent = false
        client.finishTasksAndInvalidate()
    }
}

/// Tells the session's own events from the user's.
nonisolated public enum SyntheticEvent {
    private static let state = OSAllocatedUnfairLock(initialState: Int64.random(in: 1...Int64.max))
    /// Shared with the input monitor of the app, which must not take the session's events for the user's.
    public static var marker: Int64 {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    static func mark(_ event: CGEvent) { event.setIntegerValueField(.eventSourceUserData, value: marker) }
    static func isMarked(_ event: NSEvent) -> Bool {
        event.cgEvent?.getIntegerValueField(.eventSourceUserData) == marker
    }
}

/// Posts pointer events where a mouse would.
@MainActor
final class DisplayComputer {
    nonisolated struct Frame: Equatable {
        let display: CGRect
        let pixels: CGSize

        func point(x: Double, y: Double) -> CGPoint? {
            guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < pixels.width, y < pixels.height,
                  pixels.width > 0, pixels.height > 0 else { return nil }
            return CGPoint(x: display.minX + x * display.width / pixels.width,
                           y: display.minY + y * display.height / pixels.height)
        }
    }

    struct Failure: Error {
        let code: String
        let message: String
    }

    var emit: (CGEvent) -> Void = {
        SyntheticEvent.mark($0)
        $0.post(tap: .cghidEventTap)
    }

    nonisolated deinit {}

    /// The events carry exactly the modifiers in `carrying`. Left to themselves they take the system state at creation,
    /// which can still show a chord just sent, and posting them would set that state again.
    func click(at point: CGPoint, count: Int, right: Bool, carrying: CGEventFlags = []) throws {
        let button: CGMouseButton = right ? .right : .left
        var events = [try event(.mouseMoved, at: point, button: .left, count: 1)]
        for number in 1...count {
            events.append(try event(right ? .rightMouseDown : .leftMouseDown, at: point, button: button, count: number))
            events.append(try event(right ? .rightMouseUp : .leftMouseUp, at: point, button: button, count: number))
        }
        for event in events {
            event.flags = carrying
            emit(event)
        }
    }

    private func event(_ type: CGEventType, at point: CGPoint, button: CGMouseButton, count: Int) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: type,
                                  mouseCursorPosition: point, mouseButton: button) else {
            throw Failure(code: "event_creation_failed", message: "Could not create mouse input.")
        }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        return event
    }
}

/// What a focused element calls itself.
@MainActor
struct FocusMetadata {
    let role: String
    let subrole: String?

    static func read(_ element: AXUIElement) -> FocusMetadata? {
        AXUIElementSetMessagingTimeout(element, 0.025)
        func text(_ name: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value as? String
        }
        guard let role = text(kAXRoleAttribute), !role.isEmpty else { return nil }
        return FocusMetadata(role: role, subrole: text(kAXSubroleAttribute))
    }
}

/// Key codes of the US layout by the names the model uses. `EngineKeyLayout` looks at the user's own layout first.
nonisolated enum KeyCodes {
    static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "equal": 24, "9": 25, "7": 26, "minus": 27, "8": 28, "0": 29, "right_bracket": 30, "o": 31, "u": 32,
        "left_bracket": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "quote": 39, "k": 40,
        "semicolon": 41, "backslash": 42, "comma": 43, "slash": 44, "n": 45, "m": 46, "period": 47,
        "tab": 48, "space": 49, "grave": 50, "delete": 51, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
        "f10": 109, "f11": 103, "f12": 111, "home": 115, "page_up": 116, "forward_delete": 117, "end": 119,
        "page_down": 121, "left": 123, "right": 124, "down": 125, "up": 126,
    ]
}

nonisolated struct InstalledApplication: Sendable {
    let bundleID: String
    let name: String
    let url: URL
    let localizedNames: [String]
}

/// The apps on this Mac, by every name they carry, so the model can open one by the name the user said.
nonisolated enum InstalledApplications {
    @concurrent static func discover(additionalURLs: [URL]) async throws -> [InstalledApplication] {
        let manager = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        return try scan(roots: roots, extra: additionalURLs)
    }

    private static func scan(roots: [URL], extra: [URL]) throws -> [InstalledApplication] {
        var urls = extra
        for root in roots {
            // Hidden files count: macOS keeps Safari elsewhere and marks its link in /Applications as hidden.
            guard let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                             options: .skipsPackageDescendants)
            else { continue }
            for case let url as URL in found {
                try Task.checkCancellation()
                if url.pathExtension.lowercased() == "app" { urls.append(url.resolvingSymlinksInPath()) }
            }
        }
        var apps: [String: InstalledApplication] = [:]
        for url in urls {
            try Task.checkCancellation()
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty, apps[id] == nil,
                  // Chrome and its siblings install web pages as apps whose windows belong to the browser.
                  bundle.object(forInfoDictionaryKey: "CrAppModeShortcutID") == nil else { continue }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            apps[id] = InstalledApplication(bundleID: id, name: name, url: url, localizedNames: names(in: bundle))
        }
        return apps.values.sorted { $0.bundleID < $1.bundleID }
    }

    private static func names(in bundle: Bundle) -> [String] {
        guard let resources = bundle.resourceURL else { return [] }
        var tables = [bundle.infoDictionary ?? [:]]
        if let table = list(resources.appendingPathComponent("InfoPlist.loctable")) {
            tables += table.values.compactMap { $0 as? [String: Any] }
        }
        for language in bundle.localizations {
            if let strings = list(resources.appendingPathComponent(language + ".lproj/InfoPlist.strings")) { tables.append(strings) }
        }
        var seen: Set<String> = []
        return tables.flatMap { table in ["CFBundleDisplayName", "CFBundleName"].compactMap { table[$0] as? String } }
            .filter { seen.insert($0).inserted }
    }

    private static func list(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
    }
}
