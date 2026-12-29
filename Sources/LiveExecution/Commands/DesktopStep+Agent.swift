extension DesktopStep {
    /// Something done with the coding agents of this Mac, without the screen.
    public enum Agent: Sendable, Equatable {
        /// List the open sessions.
        case list
        /// Read the latest of one or more sessions.
        case read([String])
        /// Pass the user's words on to a session.
        case send(ref: String, words: String)
        /// Give a new session a task, in a folder when the user named a project.
        case start(app: String, task: String, folder: String?)
        /// Stop what a session is doing.
        case stop(String)

        internal static let names: Set<String> = ["agents", "agentSend", "agentStart", "agentStop"]

        /// The command as the model writes it.
        public var parts: [String] {
            switch self {
            case .list: ["agents"]
            case .read(let refs): ["agents"] + refs
            case .send(let ref, let words): ["agentSend", ref, words]
            case .start(let app, let task, let folder): ["agentStart", app, task] + (folder.map { [$0] } ?? [])
            case .stop(let ref): ["agentStop", ref]
            }
        }

        internal init(_ name: String, _ values: inout UnkeyedDecodingContainer) throws {
            func literal() throws -> String { try DesktopStep.literal(values.decode(String.self)) }
            func words() throws -> String { try DesktopStep.prose(values.decode(String.self)) }
            switch name {
            case "agents":
                var refs = [String]()
                while !values.isAtEnd { refs.append(try literal()) }
                self = refs.isEmpty ? .list : .read(refs)
            case "agentSend": self = .send(ref: try literal(), words: try words())
            case "agentStart":
                self = .start(app: try literal(), task: try words(), folder: values.isAtEnd ? nil : try literal())
            case "agentStop": self = .stop(try literal())
            default: throw DesktopReply.Failure.invalid
            }
        }
    }
}
