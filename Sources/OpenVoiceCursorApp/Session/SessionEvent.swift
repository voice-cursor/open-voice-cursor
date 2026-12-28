/// News of a task in a live session. A note can hold the user's words or an answer, so it is never logged.
struct SessionEvent: Sendable, Equatable {
    enum Kind: String, Sendable {
        case started
        /// The model's own short name for the task.
        case titled
        case finished
        /// The model ended the task with a reply for the user, such as a summary.
        case answered
        /// The model needs an answer. The task waits for the user's next words.
        case asked
        /// The user took over with Esc. The task goes on when they say so.
        case paused
        case stopped, failed
    }

    let kind: Kind
    /// Counts the tasks of a session.
    let run: Int
    let note: String?

    init(_ kind: Kind, run: Int, note: String? = nil) { (self.kind, self.run, self.note) = (kind, run, note) }
}
