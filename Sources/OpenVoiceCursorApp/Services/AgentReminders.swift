import CodingAgents
import Combine
import Foundation
import LiveEngine

/// Tells the user when a coding agent is done or needs them. It compares what the open sessions are doing from one look to the
/// next, on this Mac and without a model.
@MainActor final class AgentReminders: ObservableObject {
    struct Toast: Identifiable, Equatable {
        enum Kind: Equatable { case finished, failed, needsUser }
        let id: String, app: AgentApp, kind: Kind, title: String, detail: String
        /// The app that can show the session.
        var opensIn: String?
        /// On its way out.
        var isLeaving = false
        /// Seconds it was there while the user was at the Mac.
        fileprivate var seen = 0

        fileprivate var news: String {
            switch kind {
            case .finished: "finished"
            case .failed: "failed"
            case .needsUser: "waits for the user"
            }
        }
        /// The same, to be heard.
        fileprivate var speech: String {
            switch kind {
            case .finished: "\(app.name) finished: \(title)"
            case .failed: "\(app.name) failed: \(title)"
            case .needsUser: "\(app.name) needs you: \(title)"
            }
        }
    }

    /// The most pressing first.
    @Published private(set) var toasts: [Toast] = []
    /// The pointer is on them, so they stay.
    var isHeld = false
    /// The user has the session before them already.
    var isInView: (String) -> Bool = { _ in false }

    private unowned let model: AppModel
    private var changes = AgentChanges()
    /// News that waits until Viki has let go of the mouse, so that no card comes under its clicks.
    private var waiting: [Toast] = []
    private var recent: [EngineReminder] = []
    private var watch: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    /// Finished work goes away after this many seconds. What needs the user stays.
    static let stay = 8

    init(model: AppModel) {
        self.model = model
        model.agents.onOpen = { [weak self] in self?.take($0) }
    }

    private var choice: Preferences.AgentReminders { model.preferences.codingAgents ? model.preferences.agentReminders : .off }

    /// Starts or ends the watch as the settings say.
    func follow() {
        guard choice != .off else {
            watch?.cancel()
            (watch, changes, waiting, toasts, recent) = (nil, AgentChanges(), [], [], [])
            return
        }
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                await self?.model.agents.lookForOpen(after: 4)
                // Only the end of some work is urgent, and a look costs half a second of one core.
                try? await Task.sleep(for: .seconds(self?.changes.isAnyWorking == true ? 10 : 20))
            }
        }
    }

    private func take(_ listings: [AgentApp: AgentListing]) {
        guard choice != .off else { return }
        let (news, settled) = changes.take(listings)
        waiting.removeAll { settled.contains($0.id) }
        settled.forEach(dismiss)
        for change in news where choice == .all || AgentLedger.shared.contains(change.session.id) { Task { await prepare(change) } }
    }

    func prepare(_ change: AgentChange) async {
        let session = change.session, id = session.id
        guard !isInView(id) else { return }
        await model.agents.read(id)
        let talk = model.agents.talks[id]
        // The user has stopped it themselves, or it goes on already.
        guard choice != .off, talk?.ending != .interrupted || change.kind == .needsUser,
              let now = model.agents.open?[session.app]?.sessions.first(where: { $0.id == id })?.state,
              change.kind == .needsUser ? now.needsUser : now != .working else { return }
        let kind: Toast.Kind = change.kind == .needsUser ? .needsUser : talk?.ending == .failed ? .failed : .finished
        let said = talk?.lines.last { kind == .failed ? $0.speaker == .status : $0.speaker == .agent }?.text ?? ""
        let detail = switch (kind, session.state) {
        case (.needsUser, .needsApproval): "Needs your approval"
        case (.needsUser, .hasQuestion): "Has a question for you"
        case (.needsUser, _): "Waits for you"
        default: Self.plain(said)
        }
        waiting.removeAll { $0.id == id }
        waiting.append(Toast(id: id, app: session.app, kind: kind, title: Self.plain(session.title),
                             detail: detail.isEmpty ? session.place : detail, opensIn: talk?.opensIn))
        show()
        run()
    }

    /// The first line without its marks, as there is room for one.
    static func plain(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first { $0.contains(where: \.isLetter) }.map(String.init) ?? ""
        let bare = line.trimmingCharacters(in: .whitespaces).replacing(#/^(#+|[-*>•])\s+/#, with: "")
        return (try? AttributedString(markdown: bare)).map { String($0.characters) } ?? bare
    }

    private func show() {
        let isWorking = model.hud.phase == .working
        let ready = waiting.filter { !isWorking || $0.kind == .needsUser }
        guard !ready.isEmpty else { return }
        waiting.removeAll { ready.contains($0) }
        let ids = Set(ready.map(\.id)), all = ready.reversed() + toasts.filter { !ids.contains($0.id) }
        toasts = all.filter { $0.kind == .needsUser } + all.filter { $0.kind != .needsUser }
        let now = Date()
        recent.removeAll { ids.contains($0.ref) || now.timeIntervalSince($0.at) > 1_800 }
        recent = (recent + ready.map { EngineReminder(ref: $0.id, title: $0.title, news: $0.news, at: now) }).suffix(5)
        model.pass(recent, aloud: ready.count > 1 ? "\(ready.count) agents have news." : ready.first.map { "\($0.speech)." })
    }

    /// A session that starts later knows them too.
    var known: [EngineReminder] { recent.filter { Date().timeIntervalSince($0.at) <= 1_800 } }

    private func run() {
        guard clock == nil else { return }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if toasts.isEmpty, waiting.isEmpty { return clock = nil }
                tick()
            }
        }
    }

    /// One second. It does not count while nobody is there to see it.
    func tick() {
        show()
        guard !isHeld, model.backend.secondsSinceInput < 30 else { return }
        for index in toasts.indices where toasts[index].kind != .needsUser { toasts[index].seen += 1 }
        toasts.filter { $0.seen >= Self.stay }.map(\.id).forEach(dismiss)
    }

    func dismiss(_ id: String) {
        guard let index = toasts.firstIndex(where: { $0.id == id }), !toasts[index].isLeaving else { return }
        toasts[index].isLeaving = true
        // The window closes around what is left, so it fades before it is taken out.
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            toasts.removeAll { $0.id == id && $0.isLeaving }
            if toasts.isEmpty { isHeld = false }
        }
    }

    func dismissAll() { toasts.map(\.id).forEach(dismiss) }
}
