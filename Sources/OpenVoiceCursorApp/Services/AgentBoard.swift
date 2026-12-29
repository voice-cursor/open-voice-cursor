import CodingAgents
import Foundation

/// The sessions of the coding agents, as the Agents page shows them. Nothing is looked for while the tool is off.
@MainActor final class AgentBoard: ObservableObject {
    /// Nil until they were looked for.
    @Published private(set) var open: [AgentApp: AgentListing]?
    @Published private(set) var past: [AgentApp: AgentListing] = [:]
    /// What is on the page of one session, by its id.
    @Published private(set) var talks: [String: AgentConversation] = [:]
    /// What became of the last message or stop.
    @Published private(set) var news: [String: String] = [:]
    @Published private(set) var isSending = false

    private unowned let model: AppModel
    /// Told of every look at the open sessions.
    var onOpen: ([AgentApp: AgentListing]) -> Void = { _ in }
    private var looking: Task<Void, Never>?
    private var lastLook: ContinuousClock.Instant?
    private var shelf: any AgentShelf { model.backend.agents }
    private var wanted: [AgentApp: Int] = [:]
    static let page = 50

    init(model: AppModel) { self.model = model }

    private var isOn: Bool { model.preferences.codingAgents }

    /// Not when the last look was less than so many seconds ago. One look at a time, so that an older one never ends last.
    func lookForOpen(after seconds: Double = 0) async {
        guard isOn else { return }
        if let looking { return await looking.value }
        if let lastLook, lastLook.duration(to: .now) < .seconds(seconds) { return }
        let look = Task {
            let found = await shelf.open()
            (looking, lastLook) = (nil, .now)
            guard isOn else { return }
            if found != open { open = found }
            onOpen(found)
        }
        looking = look
        await look.value
    }

    func lookForPast(_ app: AgentApp, more: Bool = false) async {
        guard isOn else { return }
        let count = (wanted[app] ?? Self.page) + (more ? Self.page : 0)
        wanted[app] = count
        let found = await shelf.past(app, limit: count)
        if found != past[app], wanted[app] == count { past[app] = found }
    }

    /// Open ones first. One that was closed a moment ago can still be in one list and already in the other.
    func sessions(_ app: AgentApp) -> [AgentSummary] {
        let now = open?[app]?.sessions ?? [], ids = Set(now.map(\.id))
        return now.sorted { $0.updated > $1.updated } + (past[app]?.sessions ?? []).filter { !ids.contains($0.id) }
    }

    func problems(_ app: AgentApp) -> [String] { [open?[app]?.problem, past[app]?.problem].compactMap { $0 } }

    func find(_ id: String) -> AgentSummary? { AgentApp.allCases.lazy.flatMap(sessions).first { $0.id == id } }

    // MARK: One session

    func read(_ id: String) async {
        guard isOn else { return }
        let talk = await shelf.conversation(id)
        if talk != talks[id] { talks[id] = talk }
    }

    /// Whether the message was handed over.
    func send(_ text: String, to id: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOn, !text.isEmpty, !isSending else { return false }
        isSending = true
        news[id] = nil
        let (isSent, words) = await shelf.message(text, to: id)
        isSending = false
        news[id] = Self.sentence(words)
        await read(id)
        return isSent
    }

    func stop(_ id: String) async {
        news[id] = Self.sentence(await shelf.stop(id))
        await lookForOpen()
        await read(id)
    }

    func show(_ id: String) { Task { await shelf.show(id) } }

    private static func sentence(_ words: String) -> String { words.prefix(1).uppercased() + words.dropFirst() + "." }
}
