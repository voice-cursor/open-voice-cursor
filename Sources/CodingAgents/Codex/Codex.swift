import Foundation

/// Codex sessions. A `codex` in a terminal runs in Codex's background service, which can be asked and told everything.
/// Any other program, such as the Codex app, an editor or Orca, runs a Codex of its own: its sessions can be read by a
/// second server and take messages through `codex queue`.
struct Codex: Sendable {
    let programs: Programs
    let home: URL
    /// The Codex app is there to show a session.
    var hasApp = false
    private static let queue = DispatchQueue(label: "codex", qos: .userInitiated, attributes: .concurrent)

    static var standardHome: URL {
        ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: NSHomeDirectory() + "/.codex")
    }

    var isUsed: Bool { FileManager.default.fileExists(atPath: home.path) }
    private var socket: URL { home.appendingPathComponent("app-server-control/app-server-control.sock") }

    // MARK: Connections

    private func service<Result: Sendable>(_ work: @escaping @Sendable (RPC) throws -> Result) async throws -> Result {
        let path = socket.resolvingSymlinksInPath().path
        return try await Self.queue.run { try work(Self.greeted(SocketWire(path: path, seconds: 5))) }
    }

    /// A server of our own, which lives as long as the work. It can read every session, and write only those nobody has open.
    private func ownServer<Result: Sendable>(_ work: @escaping @Sendable (RPC) throws -> Result) async throws -> Result {
        guard let program = programs.program(.codex) else { throw AgentFailure.notInstalled(.codex) }
        let environment = programs.environment
        return try await Self.queue.run {
            try work(Self.greeted(ProcessWire(program, ["app-server", "--listen", "stdio://"], environment: environment, seconds: 10)))
        }
    }

    private static func greeted(_ wire: any Wire) throws -> RPC {
        let rpc = RPC(wire)
        try rpc.call("initialize", ["clientInfo": RPC.client, "capabilities": ["experimentalApi": true]])
        try rpc.notify("initialized")
        return rpc
    }

    // MARK: Reading

    /// `own` are sessions started from here, which the service puts away after a minute without work.
    func list(own: Set<String>) async throws -> [AgentSession] {
        async let served = serviceSessions(own: own)
        let holders = await holders()
        let inService = try await served, known = Set(inService.filter { $0.status != .closed }.map(\.id))
        let others = holders.filter { !known.contains($0.key) }
        let elsewhere = others.isEmpty ? [] : try await ownServer { rpc in
            try Self.threads(Array(others.keys), rpc).compactMap { thread -> AgentSession? in
                guard let id = thread["id"].string, let holder = others[id] else { return nil }
                let turn = try? Self.turns(1, of: id, items: false, rpc).first
                // An approval another program waits for cannot be seen from here.
                let status: AgentSession.Status = turn.map { CodexThread.isUnderWay($0, holderStarted: ProcessOwner.started(holder)) ? .working : .idle } ?? .idle
                return CodexThread.session(thread, status: status, host: .program(ProcessOwner.app(of: holder)))
            }
        }
        let open = Set(elsewhere.map(\.id))
        return elsewhere + inService.filter { !open.contains($0.id) }
    }

    /// The last used first, and whether there are more.
    func history(limit: Int, without open: Set<String>) async throws -> (sessions: [AgentSession], hasMore: Bool) {
        try await ownServer { rpc in
            var found = [AgentSession](), cursor: String?
            repeat {
                var wanted: [String: Any] = ["limit": 50, "sortKey": "updated_at", "currentAccountOnly": true, "modelProviders": [String]()]
                if let cursor { wanted["cursor"] = cursor }
                let page = try rpc.call("thread/list", wanted)
                found += page["data"].array.compactMap { CodexThread.session($0, status: .closed, host: .nowhere) }.filter { !open.contains($0.id) }
                cursor = page["nextCursor"].string
            } while found.count < limit && cursor != nil
            return (Array(found.prefix(limit)), found.count > limit || cursor != nil)
        }
    }

    private func serviceSessions(own: Set<String>) async throws -> [AgentSession] {
        guard FileManager.default.fileExists(atPath: socket.path) else { return [] }
        do {
            return try await service { rpc in
                let loaded = Set(try rpc.call("thread/loaded/list")["data"].array.compactMap(\.string)), wanted = loaded.union(own)
                return try Self.threads(Array(wanted), rpc).compactMap { thread in
                    CodexThread.session(thread, status: loaded.contains(thread["id"].string ?? "") ? CodexThread.status(thread["status"]) : .closed, host: .service)
                }
            }
        } catch let failure as AgentFailure where failure == .closed {
            // The socket outlives a service that has quit.
            return []
        }
    }

    private static func threads(_ ids: [String], _ rpc: RPC) throws -> [JSON] {
        guard !ids.isEmpty else { return [] }
        return try rpc.call("thread/list", ["includedThreadIds": ids.sorted(), "currentAccountOnly": true, "modelProviders": [String]()])["data"].array
    }

    /// Newest first.
    private static func turns(_ count: Int, of id: String, items: Bool, _ rpc: RPC) throws -> [JSON] {
        try rpc.call("thread/turns/list", ["threadId": id, "limit": count, "sortDirection": "desc", "itemsView": items ? "full" : "notLoaded"])["data"].array
    }

    /// Whoever writes a session holds a lock named after it.
    private func holders() async -> [String: Int32] {
        let folder = home.appendingPathComponent("thread-writer-locks").path
        let held = try? await programs.run(URL(fileURLWithPath: "/usr/sbin/lsof"), ["-F", "pn", "+d", folder], seconds: 5)
        return CodexThread.holders(held?.text ?? "")
    }

    func read(_ session: AgentSession) async throws -> AgentReading {
        let work: @Sendable (RPC) throws -> AgentReading = { rpc in
            let turns = try Self.turns(4, of: session.id, items: true, rpc)
            var reading = AgentReading(entries: turns.reversed().flatMap(CodexThread.entries), ending: turns.first.flatMap(CodexThread.ending))
            if session.status == .waitingForApproval { reading.approval = Self.approval(of: session.id, rpc) }
            return reading
        }
        return session.host == .service ? try await service(work) : try await ownServer(work)
    }

    /// The service repeats an open question to whoever joins the session. It is only read; the user answers it.
    private static func approval(of id: String, _ rpc: RPC) -> String? {
        guard (try? rpc.call("thread/resume", ["threadId": id, "excludeTurns": true])) != nil, let asked = rpc.request(where: {
            $0["method"].string?.hasSuffix("requestApproval") == true && $0["params"]["threadId"].string == id
        }) else { return nil }
        return [asked["params"]["command"].string.map { "run \($0)" } ?? "change files", asked["params"]["reason"].string].compactMap { $0 }.joined(separator: ". ")
    }

    // MARK: Writing

    func send(_ text: String, to session: AgentSession) async throws -> AgentDelivery {
        if session.host == .nowhere {
            guard !hasApp else { return try await hold(text, for: session.id) }
            if !FileManager.default.fileExists(atPath: socket.path) { try await startService() }
        } else if session.host != .service { return try await queue(text, for: session.id) }
        return try await service { rpc in
            let message: [String: Any] = ["threadId": session.id, "input": Self.input(text)]
            if session.status == .closed { try rpc.call("thread/resume", ["threadId": session.id, "excludeTurns": true]) }
            if session.status == .working || session.status == .waitingForAnswer {
                let turn = try Self.turns(1, of: session.id, items: false, rpc).first
                if let turn = turn?["id"].string, (try? rpc.call("turn/steer", message.merging(["expectedTurnId": turn]) { $1 })) != nil { return .joined }
                // It has just ended, or is of a kind that takes nothing while it runs.
                try rpc.call("thread/queue/add", message)
                return .queued
            }
            try rpc.call("turn/start", message)
            Thread.sleep(forTimeInterval: 0.3)
            let turn = try Self.turns(1, of: session.id, items: false, rpc).first
            if let turn, turn["status"].string == "failed" {
                return .refused("Codex failed at once: " + AgentText.clean(turn["error"]["message"].string ?? "no reason given", limit: 200))
            }
            return .arrived
        }
    }

    private static func input(_ text: String) -> [[String: Any]] { [["type": "text", "text": text, "text_elements": [Any]()]] }

    /// Leaves the message in the queue of a session nobody has open. The app runs it once it shows the session.
    private func hold(_ text: String, for id: String) async throws -> AgentDelivery {
        guard let program = programs.program(.codex) else { throw AgentFailure.notInstalled(.codex) }
        guard try await programs.run(program, ["queue", "--thread", id, "--message", text], seconds: 15).status == 0 else { return .refused("Codex did not take the message") }
        return .queued
    }

    /// The program that has the session open picks the message up by itself.
    private func queue(_ text: String, for id: String) async throws -> AgentDelivery {
        guard let program = programs.program(.codex) else { throw AgentFailure.notInstalled(.codex) }
        let sent = Date().timeIntervalSince1970.rounded(.down)
        guard try await programs.run(program, ["queue", "--thread", id, "--message", text], seconds: 15).status == 0 else { return .refused("Codex did not take the message") }
        return try await ownServer { rpc in
            for _ in 0..<4 {
                if try Self.turns(2, of: id, items: true, rpc).contains(where: { CodexThread.carries(text, since: sent, $0) }) { return .arrived }
                Thread.sleep(forTimeInterval: 0.3)
            }
            return .queued
        }
    }

    /// A new session with the user's own defaults. For the Codex app it is only made, with the task waiting in its
    /// queue: the app runs it once it opens the session.
    func start(_ task: String, in folder: URL, forApp: Bool) async throws -> AgentSession {
        let title = String(task.split(separator: "\n").first?.prefix(60) ?? "New task")
        let make: @Sendable (RPC) throws -> AgentSession = { rpc in
            let thread = try rpc.call("thread/start", ["cwd": folder.path])["thread"]
            guard let session = CodexThread.session(thread, status: .working, host: forApp ? .program("the Codex app") : .service) else { throw AgentFailure("Codex did not start a session.") }
            try rpc.call("thread/name/set", ["threadId": session.id, "name": title])
            if !forApp { try rpc.call("turn/start", ["threadId": session.id, "input": Self.input(task)]) }
            return session
        }
        guard forApp else {
            if !FileManager.default.fileExists(atPath: socket.path) { try await startService() }
            return try await service(make)
        }
        let session = try await ownServer(make)
        guard let program = programs.program(.codex), try await programs.run(program, ["queue", "--thread", session.id, "--message", task], seconds: 15).status == 0 else {
            throw AgentFailure("Codex made a session but did not take the task.")
        }
        return session
    }

    private func startService() async throws {
        guard let program = programs.program(.codex) else { throw AgentFailure.notInstalled(.codex) }
        guard try await programs.run(program, ["app-server", "daemon", "start"], seconds: 20).status == 0 else { throw AgentFailure("Codex's background service did not start.") }
    }

    /// Stops what it is doing. The session stays open. False when it was not doing anything.
    func stop(_ session: AgentSession) async throws -> Bool {
        try await service { rpc in
            guard let turn = try Self.turns(1, of: session.id, items: false, rpc).first, turn["status"].string == "inProgress", let id = turn["id"].string else { return false }
            try rpc.call("turn/interrupt", ["threadId": session.id, "turnId": id])
            return true
        }
    }
}
