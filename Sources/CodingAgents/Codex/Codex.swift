import Foundation

/// Codex sessions. A `codex` in a terminal runs in Codex's background service, which can be asked and told everything.
/// Any other program, such as the Codex app, an editor or Orca, runs a Codex of its own: its sessions can be read by a
/// second server and take messages through `codex queue`.
struct Codex: Sendable {
    let computer: Computer
    private static let queue = DispatchQueue(label: "codex", qos: .userInitiated, attributes: .concurrent)

    // MARK: Connections

    private func service<Result: Sendable>(_ work: @escaping @Sendable (RPC) throws -> Result) async throws -> Result {
        try await Self.queue.run { [computer] in
            try work(Self.greeted(SocketWire(computer.open(#"exec "$codex" app-server proxy"#, seconds: 8))))
        }
    }

    /// A server of our own, which lives as long as the work. It can read every session, and write only those nobody has open.
    private func ownServer<Result: Sendable>(_ work: @escaping @Sendable (RPC) throws -> Result) async throws -> Result {
        try await Self.queue.run { [computer] in
            try work(Self.greeted(LineWire(computer.open(#"exec "$codex" app-server --listen stdio://"#, seconds: 10))))
        }
    }

    private static func greeted(_ wire: any Wire) throws -> RPC {
        let rpc = RPC(wire)
        try rpc.call("initialize", ["clientInfo": RPC.client, "capabilities": ["experimentalApi": true]])
        try rpc.notify("initialized")
        return rpc
    }

    // MARK: Reading

    private struct Scene { var home = "", hasService = false, holders = [String: Int32]() }

    /// Prints nothing where Codex was never used. Whoever writes a session holds a lock named after it. Linux often has
    /// no `lsof`, and shows the same under `/proc`.
    private func look() async throws -> Scene? {
        let answer = try await computer.run(#"""
            home=${CODEX_HOME:-$HOME/.codex}
            [ -d "$home" ] || exit 0
            command -v "$codex" >/dev/null || exit 127
            printf '%s\n' "$HOME"
            [ -S "$home/app-server-control/app-server-control.sock" ] && echo service || echo none
            if command -v lsof >/dev/null; then lsof -F pn +d "$home/thread-writer-locks" 2>/dev/null
            else find /proc/[0-9]*/fd -lname '*/thread-writer-locks/*.lock' -printf '%h\nn%l\n' 2>/dev/null | sed 's,^/proc/\([0-9]*\)/fd$,p\1,'
            fi
            exit 0
            """#, seconds: 10)
        guard answer.status != 127 else { throw AgentFailure.notInstalled(.codex) }
        guard answer.status == 0 else { throw AgentFailure("Codex could not be looked for.") }
        let lines = answer.text.split(separator: "\n", maxSplits: 2).map(String.init)
        guard lines.count > 1 else { return nil }
        return Scene(home: lines[0], hasService: lines[1] == "service", holders: CodexThread.holders(lines.count > 2 ? lines[2] : ""))
    }

    /// `own` are sessions started from here, which the service puts away after a minute without work.
    func list(own: Set<String>) async throws -> [AgentSession] {
        guard let scene = try await look() else { return [] }
        let isHere = computer.host == nil
        let inService = scene.hasService ? try await serviceSessions(own: own) : [], known = Set(inService.filter { $0.status != .closed }.map(\.id))
        let others = scene.holders.filter { !known.contains($0.key) }
        let elsewhere = others.isEmpty ? [] : try await ownServer { rpc in
            try Self.threads(Array(others.keys), rpc).compactMap { thread -> AgentSession? in
                guard let id = thread["id"].string, let holder = others[id] else { return nil }
                let turn = try? Self.turns(1, of: id, items: false, rpc).first
                // An approval another program waits for cannot be seen from here.
                let status: AgentSession.Status = turn.map { $0["status"].string == "inProgress" ? .working : .idle } ?? .idle
                return CodexThread.session(thread, status: status, host: .program(isHere ? ProcessOwner.app(of: holder) : nil))
            }
        }
        let open = Set(elsewhere.map(\.id))
        return (elsewhere + inService.filter { !open.contains($0.id) }).map { $0.on(computer.host, home: scene.home) }
    }

    private func serviceSessions(own: Set<String>) async throws -> [AgentSession] {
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

    func read(_ session: AgentSession) async throws -> AgentReading {
        let work: @Sendable (RPC) throws -> AgentReading = { rpc in
            var reading = AgentReading(entries: try Self.turns(4, of: session.id, items: true, rpc).reversed().flatMap(CodexThread.entries))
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
        guard session.host == .service else { return try await queue(text, for: session.id) }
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

    /// The program that has the session open picks the message up by itself.
    private func queue(_ text: String, for id: String) async throws -> AgentDelivery {
        // The other computer's clock may differ a little.
        let sent = Date().timeIntervalSince1970.rounded(.down) - (computer.host == nil ? 0 : 5)
        guard try await enqueue(text, for: id) else { return .refused("Codex did not take the message") }
        return try await ownServer { rpc in
            for _ in 0..<4 {
                if try Self.turns(2, of: id, items: true, rpc).contains(where: { CodexThread.carries(text, since: sent, $0) }) { return .arrived }
                Thread.sleep(forTimeInterval: 0.3)
            }
            return .queued
        }
    }

    private func enqueue(_ text: String, for id: String) async throws -> Bool {
        try await computer.run(#"exec "$codex" queue --thread "$1" --message "$2""#, [id, text], seconds: 15).status == 0
    }

    /// A new session with the user's own defaults. For the Codex app it is only made, with the task waiting in its
    /// queue: the app runs it once it opens the session.
    func start(_ task: String, in folder: String, forApp: Bool) async throws -> AgentSession {
        let title = String(task.split(separator: "\n").first?.prefix(60) ?? "New task")
        let make: @Sendable (RPC) throws -> AgentSession = { rpc in
            let thread = try rpc.call("thread/start", ["cwd": folder])["thread"]
            guard var session = CodexThread.session(thread, status: .working, host: forApp ? .program("the Codex app") : .service) else { throw AgentFailure("Codex did not start a session.") }
            try rpc.call("thread/name/set", ["threadId": session.id, "name": title])
            session.title = title
            if !forApp { try rpc.call("turn/start", ["threadId": session.id, "input": Self.input(task)]) }
            return session
        }
        guard forApp else {
            guard let scene = try await look() else { throw AgentFailure.notInstalled(.codex) }
            if !scene.hasService { try await startService() }
            return try await service(make).on(computer.host, home: scene.home)
        }
        let session = try await ownServer(make)
        guard try await enqueue(task, for: session.id) else { throw AgentFailure("Codex made a session but did not take the task.") }
        return session
    }

    private func startService() async throws {
        let answer = try await computer.run(#"exec "$codex" app-server daemon start >/dev/null 2>&1 </dev/null"#, seconds: 20)
        guard answer.status == 0 else { throw AgentFailure("Codex's background service did not start.") }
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
