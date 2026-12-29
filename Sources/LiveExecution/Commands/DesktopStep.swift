import Foundation

/// A bounded operation decoded from one complete JSON array. The host owns all input authority.
public enum DesktopStep: Decodable, Sendable, Equatable {
    /// A point in the overview, never in a magnified image.
    public struct Point: Sendable, Equatable {
        /// Distance from the left edge in pixels.
        public let pixelX: Int
        /// Distance from the top edge in pixels.
        public let pixelY: Int

        fileprivate init(_ values: inout UnkeyedDecodingContainer) throws {
            pixelX = try values.decode(Int.self)
            pixelY = try values.decode(Int.self)
            guard (0..<8192).contains(pixelX), (0..<8192).contains(pixelY) else { throw DesktopReply.Failure.invalid }
        }
    }

    /// A single pointer gesture.
    public enum Gesture: String, Sendable {
        /// Primary click.
        case click
        /// Model-declared reversible selection, still subject to native control checks.
        case select
        /// Double primary click.
        case double
        /// Context menu.
        case context
        /// Hover.
        case move
    }

    /// Check the window and local target before sending the gesture.
    case pointer(Gesture, Point)
    /// A pointer move timed at a speed in desktop points per second.
    case glide(Point, Int)
    /// Drag within the same verified window.
    case drag(Point, Point)
    /// Signed picture pixels, positive downward.
    case scroll(Point, Int)
    /// Vertical and horizontal motion in picture pixels at the same point.
    case wheel(Point, Int, Int)
    /// Bounded annotation operation on the current display.
    case drawing(Drawing)
    /// Delay the next event in the same response.
    case sleep(Int)
    /// End the current sharing session.
    case hangup
    /// Switch to an installed application.
    case open(String)
    /// One allowed navigation chord.
    case key(String)
    /// A macOS symbolic hotkey by name, pressed with whatever keys the user assigned to it.
    case hotkey(String)
    /// One fully specified sequence. The host validates each key again at dispatch.
    case keys([String])
    /// Text to type where the keyboard is.
    case write(String)
    /// Words the user is dictating, as far as they were heard. The host goes on typing what follows.
    case dictate(String)
    /// Start a streaming editor command.
    case begin(Int)
    /// Append a validated fragment to this editor command.
    case delta(Int, String)
    /// Commit the held grapheme.
    case ready(Int)
    /// Discard the unfinished suffix and stop this batch.
    case cancelled(Int)
    /// Press a supported native key until release.
    case hold(String)
    /// Begin a primary-button drag on a verified control.
    case anchor(Point)
    /// Press another mouse button on a verified control.
    case button(String, Point)
    /// Release a pressed key or mouse button.
    case lift(String)
    /// Release every pressed input.
    case release
    /// A non-interactive annotation in overview coordinates.
    case mark(String, Point, Point, Pen)
    /// Clear current annotations.
    case clearAnnotations
    /// Show what is about to happen at a point for some milliseconds before going on.
    case confirm(Int, Point, String)
    /// Wait until a monotonic time in seconds.
    case wait(Double)
    /// Request a new observation.
    case observe
    /// Read the front browser page as text, off the screen.
    case page
    /// Click a numbered element of the page that was read.
    case pageClick(Int)
    /// Set the value of a numbered field of the page that was read.
    case pageFill(Int, String)
    /// Hand a task to the background worker.
    case delegate(String)
    /// Work with the coding agents of this Mac, off the screen.
    case agent(Agent)
    /// Ask for a prior scene as read-only evidence.
    case recall
    /// A retained page in the current session. Read-only, with no input authority.
    case historyPage(Int)
    /// Request a detail image centered on the point.
    case inspect(Point)
    /// Read running application names.
    case apps
    /// Show another display in the picture.
    case display(Int)
    /// Keep a fact in session memory.
    case note(String)
    /// Clear the note with this number, counted from 1.
    case unnote(Int)
    /// The model's own one-line statement of what the user wants.
    case task(String)
    /// A few words that name the task for the user.
    case title(String)
    /// End the turn with a question.
    case ask(String)
    /// End the turn with a text answer.
    case answer(String)
    /// End the task although something the user asked for is not met: what is missing and why.
    case unfinished(String)
    /// Request verification of the result.
    case done
    /// Drop the current task.
    case cancel

    /// A selection uses exactly the same guarded primary click as a regular action.
    public var physical: Self {
        if case .pointer(.select, let point) = self { return .pointer(.click, point) }
        if case .dictate(let text) = self { return .write(text) }
        return self
    }

    /// Non-sensitive operation identifier for receipts.
    public var name: String {
        switch self {
        case .pointer(let gesture, _): gesture.rawValue
        case .glide: "move"
        case .drag: "drag"
        case .scroll, .wheel: "scroll"
        case .drawing(let operation): operation.kind.rawValue
        case .sleep: "sleep"
        case .hangup: "hangup"
        case .open: "open"
        case .key: "key"
        case .hotkey: "hotkey"
        case .keys: "keys"
        case .write: "write"
        case .dictate: "dictate"
        case .begin: "begin"
        case .delta: "delta"
        case .ready: "ready"
        case .cancelled: "cancelled"
        case .hold, .anchor, .button: "hold"
        case .release, .lift: "release"
        case .mark(let kind, _, _, _): kind
        case .clearAnnotations: "clearAnnotations"
        case .confirm: "confirm"
        case .wait: "wait"
        case .observe: "observe"
        case .page: "page"
        case .pageClick: "pageClick"
        case .pageFill: "pageFill"
        case .delegate: "delegate"
        case .agent(let command): command.parts[0]
        case .recall, .historyPage: "recall"
        case .inspect: "inspect"
        case .apps: "apps"
        case .display: "display"
        case .note, .unnote: "note"
        case .task: "task"
        case .title: "title"
        case .ask: "ask"
        case .answer: "answer"
        case .unfinished: "unfinished"
        case .done: "done"
        case .cancel: "cancel"
        }
    }

    /// Reject trailing arguments, unsupported operations and text capable of submitting a form.
    public init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        let name = try values.decode(String.self)
        if let kind = Gesture(rawValue: name) {
            let point = try Point(&values)
            if kind == .move, !values.isAtEnd {
                let speed = try values.decode(Int.self)
                guard speed >= 1 else { throw DesktopReply.Failure.invalid }
                self = .glide(point, speed)
            } else {
                self = .pointer(kind, point)
            }
        } else if Agent.names.contains(name) {
            self = .agent(try Agent(name, &values))
        } else if let kind = DrawingKind(rawValue: name) {
            self = .drawing(try Drawing(kind, values: &values))
        } else {
            self = try Self.operation(name, values: &values)
        }
        guard values.isAtEnd else { throw DesktopReply.Failure.invalid }
    }

    private static func operation(_ name: String, values: inout UnkeyedDecodingContainer) throws -> Self {
        switch name {
        case "keys":
            let values = try values.decode([String].self)
            guard let keys = DesktopKeyboard().sequence(values) else { throw DesktopReply.Failure.invalid }
            return .keys(keys)
        case "drag": return try .drag(Point(&values), Point(&values))
        case "scroll": return try scroll(&values)
        case "sleep":
            let value = try values.decode(Int.self)
            guard value > 0, UInt32(exactly: value) != nil else { throw DesktopReply.Failure.invalid }
            return .sleep(value)
        case "wait":
            let value = try values.decode(Double.self)
            guard value.isFinite, value >= 0 else { throw DesktopReply.Failure.invalid }
            return .wait(value)
        default: return try remaining(name, values: &values)
        }
    }

    private static func scroll(_ values: inout UnkeyedDecodingContainer) throws -> Self {
        let point = try Point(&values)
        let count = try values.decode(Int.self)
        let horizontal = values.isAtEnd ? 0 : try values.decode(Int.self)
        let range = -(Int(Int32.max) / 3)...(Int(Int32.max) / 3)
        guard range.contains(count), range.contains(horizontal),
              count != 0 || horizontal != 0 else { throw DesktopReply.Failure.invalid }
        if horizontal != 0 { return .wheel(point, count, horizontal) }
        return .scroll(point, count)
    }

    /// A note to keep, or the number of one to clear.
    private static func note(_ values: inout UnkeyedDecodingContainer) throws -> Self {
        if let number = try? values.decode(Int.self) {
            guard number >= 1 else { throw DesktopReply.Failure.invalid }
            return .unnote(number)
        }
        return try .note(prose(values.decode(String.self)))
    }

    private static func history(_ values: inout UnkeyedDecodingContainer) throws -> Self {
        if values.isAtEnd { return .recall }
        let page = try values.decode(Int.self)
        guard page > 0 else { throw DesktopReply.Failure.invalid }
        return .historyPage(page)
    }

    private static func remaining(_ name: String, values: inout UnkeyedDecodingContainer) throws -> Self {
        switch name {
        case "observe": return .observe
        case "page": return .page
        case "pageClick": return try .pageClick(identifier(&values))
        case "pageFill":
            let element = try identifier(&values)
            let value = try values.decode(String.self)
            guard value.utf8.count <= DesktopReply.maximumCommandBytes else { throw DesktopReply.Failure.invalid }
            return .pageFill(element, value)
        case "recall": return try history(&values)
        case "inspect": return try .inspect(Point(&values))
        case "apps": return .apps
        default: return try control(name, values: &values)
        }
    }

    private static func control(_ name: String, values: inout UnkeyedDecodingContainer) throws -> Self {
        switch name {
        case "display": return try .display(identifier(&values))
        case "done", "finish": return .done
        case "confirm":
            let duration = try values.decode(Int.self)
            guard (1...60_000).contains(duration) else { throw DesktopReply.Failure.invalid }
            let point = try Point(&values)
            return try .confirm(duration, point, prose(values.decode(String.self)))
        case "note": return try note(&values)
        case "hotkey":
            let value = try values.decode(String.self)
            guard (1...40).contains(value.count), value.allSatisfy({ $0.isASCII && $0.isLetter }) else {
                throw DesktopReply.Failure.invalid
            }
            return .hotkey(value)
        case "cancel", "stop": return .cancel
        default: return try event(name, values: &values)
        }
    }

    private static func event(_ name: String, values: inout UnkeyedDecodingContainer) throws -> Self {
        if name == "hold" || name == "release" { return try held(name, values: &values) }
        switch name {
        case "hangup": return .hangup
        case "begin": return try .begin(values.decode(Int.self))
        case "delta": return try .delta(values.decode(Int.self), values.decode(String.self))
        case "ready": return try .ready(values.decode(Int.self))
        case "cancelled": return try .cancelled(values.decode(Int.self))
        case "clearAnnotations": return .clearAnnotations
        case "circle", "rect", "line", "arrow":
            let start = try Point(&values)
            let end = try Point(&values)
            let pen = values.isAtEnd ? Pen() : try values.decode(Pen.self)
            return .mark(name, start, end, pen)
        default: return try text(name, value: values.decode(String.self))
        }
    }

    private static func held(_ name: String, values: inout UnkeyedDecodingContainer) throws -> Self {
        if name == "release", values.isAtEnd { return .release }
        let value = try values.decode(String.self).lowercased()
        if ["primary", "secondary", "middle"].contains(value) {
            if name == "release" { return .lift(value) }
            if value == "primary" { return try .anchor(Point(&values)) }
            return try .button(value, Point(&values))
        }
        let key = try DesktopKeyboard().heldKey(value)
        return name == "release" ? .lift(key) : .hold(key)
    }

    fileprivate static func identifier(_ values: inout UnkeyedDecodingContainer) throws -> Int {
        let value = try values.decode(Int.self)
        guard (0...65535).contains(value) else { throw DesktopReply.Failure.invalid }
        return value
    }
}

extension DesktopStep {
    /// Wire geometry or canvas management operation.
    public enum DrawingKind: String, Sendable {
        /// Two opposite corners.
        case box, fill, platter
        /// Start, control point and end.
        case arc
        /// Connected points.
        case polyline, ink
        /// Short callout anchored to one point.
        case label
        /// Named display-local canvases.
        case canvas, canvasList, activate, dismiss
        /// Direction for subsequent callouts in degrees.
        case angle
    }

    /// Untrusted shapes are decoded before any AppKit layer is created.
    public struct Drawing: Equatable, Sendable {
        /// The requested drawing operation.
        public let kind: DrawingKind
        /// Bounded overview pixels.
        public private(set) var points: [Point] = []
        /// Short label, never a log field.
        public private(set) var caption: String?
        /// Canvas identifier or angle.
        public private(set) var number: Int?

        private static func angle(_ values: inout UnkeyedDecodingContainer) throws -> Int {
            let degrees = try values.decode(Int.self)
            guard (-360...360).contains(degrees) else { throw DesktopReply.Failure.invalid }
            return degrees
        }

        fileprivate init(_ kind: DrawingKind, values: inout UnkeyedDecodingContainer) throws {
            self.kind = kind
            switch kind {
            case .canvasList: break
            case .canvas, .activate, .dismiss: number = try DesktopStep.identifier(&values)
            case .angle:
                number = try Self.angle(&values)
            case .label:
                points = [try Point(&values)]
                let text = try DesktopStep.prose(values.decode(String.self))
                caption = text
            case .box, .fill, .platter: points = try [Point(&values), Point(&values)]
            case .arc: points = try [Point(&values), Point(&values), Point(&values)]
            case .polyline, .ink:
                while !values.isAtEnd { points.append(try Point(&values)) }
                guard points.count >= 2 else { throw DesktopReply.Failure.invalid }
            }
        }
    }
}
