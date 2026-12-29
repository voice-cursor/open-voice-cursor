import AppKit
import CodingAgents
import Providers
import SwiftUI
import XCTest
@testable import OpenVoiceCursorApp

/// The one window and how it makes room for a session. No window here reaches the screen.
@MainActor final class WorkbenchTests: XCTestCase {
    private var opened: [FakeWindow] = []
    private var activations = 0, asides = 0, recordingsRevealed = 0
    private var isInFront = false
    private var panel: FakePanel!

    private func makeDelegate(_ model: AppModel) -> AppDelegate {
        var desk = AppDelegate.Desk()
        desk.activate = { [unowned self] in activations += 1 }
        desk.stepAside = { [unowned self] in asides += 1 }
        desk.isInFront = { [unowned self] in isInFront }
        desk.openRecordings = { [unowned self] in recordingsRevealed += 1 }
        desk.makeWindow = { [unowned self] controller in
            let window = FakeWindow(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
            window.contentViewController = controller
            opened.append(window)
            return window
        }
        let delegate = AppDelegate(model: model, desk: desk)
        delegate.makeHUD { [unowned self] in
            panel = FakePanel(contentRect: $0, styleMask: $1, backing: .buffered, defer: true)
            return panel
        }
        return delegate
    }

    func testTheMenuBarHasTheUsualShortcuts() throws {
        let app = NSApplication.shared, previous = app.mainMenu
        defer { app.mainMenu = previous }
        makeDelegate(AppModel(backend: FakeBackend()))
            .applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        let edit = try XCTUnwrap(app.mainMenu?.item(withTitle: "Edit")?.submenu)
        let expected: [(key: String, action: Selector)] = [
            ("x", #selector(NSText.cut(_:))), ("c", #selector(NSText.copy(_:))),
            ("v", #selector(NSText.paste(_:))), ("a", #selector(NSText.selectAll(_:))),
        ]
        for (key, action) in expected {
            let item = try XCTUnwrap(edit.items.first { $0.keyEquivalent == key }, key)
            XCTAssertEqual(item.action, action)
            // A fixed target would bypass the focused field and its password protection.
            XCTAssertNil(item.target)
        }
        XCTAssertNotNil(app.mainMenu?.items.first?.submenu?.items.first { $0.keyEquivalent == "q" })
    }

    func testVoiceStartsAndTheWorkbenchStepsAside() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend), delegate = makeDelegate(model)
        await delegate.start(.voice)
        XCTAssertTrue(model.hasLive && model.talking)
        XCTAssertEqual(asides, 1)
        XCTAssertFalse(delegate.hud?.state.typing == true)
        XCTAssertTrue(opened.isEmpty)
    }

    func testATypedRequestStartsTypingAndIsSentOnce() async {
        let backend = FakeBackend(grants: .executeAndTalk)
        let model = await connectedModel(backend), delegate = makeDelegate(model)
        delegate.place.draft = "Open Notes"
        await delegate.start(.typing, words: "Open Notes")
        XCTAssertEqual(backend.runs[0].submits, ["Open Notes"])
        XCTAssertFalse(model.talking)
        XCTAssertEqual(delegate.place.draft, "")
        XCTAssertFalse(backend.permissionCalls.contains { $0.0 == .microphone && $0.1 }, "typing never asks for the microphone")

        // While it runs, more words join the same session.
        await delegate.start(.typing, words: "And close it")
        XCTAssertEqual(backend.liveRequests.count, 1)
        XCTAssertEqual(backend.runs[0].submits, ["Open Notes", "And close it"])
    }

    func testTheRequestWaitsUntilTheOtherAppIsInFront() async {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend), delegate = makeDelegate(model)
        isInFront = true
        let start = Task { await delegate.start(.typing, words: "Open Notes") }
        while asides == 0 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(backend.runs[0].submits, [])
        isInFront = false
        await start.value
        XCTAssertEqual(backend.runs[0].submits, ["Open Notes"])
    }

    func testStartingWithoutWordsOpensTheField() async {
        let model = await connectedModel(FakeBackend(grants: .execute)), delegate = makeDelegate(model)
        await delegate.start(.typing)
        XCTAssertTrue(delegate.hud?.state.typing == true && panel.hasKeyboard)
    }

    func testNothingStartsBeforeTheSetupIsDone() async {
        let backend = FakeBackend()
        let model = AppModel(backend: backend), delegate = makeDelegate(model)
        delegate.place.draft = "Open Notes"
        delegate.place.page = .settings
        await delegate.start(.voice)
        XCTAssertEqual(model.setupNeeded, .model)
        XCTAssertEqual(delegate.place.page, .home)
        XCTAssertEqual(opened.count, 1)

        model.draft.key = "test-key"
        await delegate.start(.typing, words: "Open Notes")
        XCTAssertEqual(model.setupNeeded, .access)
        XCTAssertFalse(backend.permissionCalls.contains { $0.1 }, "macOS asks only when the user presses Allow")
        XCTAssertEqual([asides, backend.liveRequests.count, backend.visionCalls], [0, 0, 0])
        XCTAssertEqual(delegate.place.draft, "Open Notes")

        backend.grants = .execute
        await delegate.start(.typing, words: "Open Notes")
        XCTAssertNil(model.setupNeeded, "the microphone is not needed for typing")
        XCTAssertEqual(backend.visionCalls, 1, "a new key is checked by the start itself")
        XCTAssertEqual(backend.runs[0].submits, ["Open Notes"])
    }

    func testTheSetupCanBeClosedAndTheNextPressOpensItAgain() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = AppModel(backend: backend), delegate = makeDelegate(model)
        delegate.place.isSetupClosed = true
        await delegate.start(.voice)
        XCTAssertFalse(delegate.place.isSetupClosed)
        XCTAssertFalse(model.hasLive)
        XCTAssertEqual(delegate.place.page, .home)
    }

    func testAModelThatFailedOrWasNeverCheckedOnThisMacKeepsTheSetupOpen() async {
        let backend = FakeBackend(grants: .execute), model = AppModel(backend: backend)
        await model.refreshPermissions()
        backend.visionError = ProviderError.unauthorized
        model.draft.key = "old-key"
        await model.verifyModel()
        XCTAssertEqual(model.setupNeeded, .model)

        model.draft = ProviderDraft(service: .ollama, model: "qwen3-vl:8b", effort: nil)
        XCTAssertEqual(model.setupNeeded, .model, "a server without a key is not enough")
        backend.visionError = nil
        await model.verifyModel()
        XCTAssertNil(model.setupNeeded)
    }

    func testAPermissionNobodyLookedAtIsNotMissing() async {
        let model = await connectedModel(FakeBackend())
        XCTAssertNil(model.setupNeeded, "nothing jumps into view right after launch")
        await model.refreshPermissions()
        XCTAssertEqual(model.setupNeeded, .access)
    }

    func testTheVoiceStepComesBeforeAccessAndEveryAnswerCounts() async {
        let backend = FakeBackend(), model = await connectedModel(backend)
        await model.refreshPermissions()
        model.change { $0.voice = nil }
        XCTAssertEqual(model.setupNeeded, .voice)
        XCTAssertFalse(model.canSpeak)
        model.voices.turnOff()
        XCTAssertEqual(model.setupNeeded, .access, "typing only is an answer too")
        XCTAssertFalse(model.canSpeak)
        XCTAssertEqual(model.preferredInput, .typing)
        let chosen = await model.voices.use(.openAI)
        XCTAssertTrue(chosen)
        XCTAssertTrue(model.canSpeak)
        XCTAssertEqual(backend.checkedVoices.map(\.key), ["test-key"], "the key of the model is used again")
    }

    func testWithoutAVoiceModelNoWayIntoVoiceOpens() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = await connectedModel(backend), delegate = makeDelegate(model)
        await model.refreshPermissions()
        model.voices.turnOff()
        await delegate.start(.voice)
        XCTAssertFalse(model.talking)
        XCTAssertEqual(model.missing, .voice)
        XCTAssertEqual(backend.liveRequests.count, 0)
        await delegate.start(.typing)
        await model.toggleTalk()
        XCTAssertFalse(model.talking)
        XCTAssertNil(backend.liveRequests.first?.hearing)
        XCTAssertEqual(backend.runs.first?.heard, [])
    }

    func testTheSetupStaysUntilItsLastButtonIsPressed() async throws {
        let backend = FakeBackend(), place = BenchPlace()
        let model = await connectedModel(backend)
        await model.refreshPermissions()
        try render(Workbench(model: model, place: place), size: size, name: "setup-stays")
        backend.grants = .execute
        await model.refreshPermissions()
        XCTAssertNil(model.setupNeeded)
        let host = NSHostingView(rootView: Workbench(model: model, place: place))
        place.setup = .access
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(place.setup, .access, "it does not vanish under the user's hand")
        place.page = .settings
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(place.setup)
    }

    func testDrawsTheSetup() async throws {
        let backend = FakeBackend(), place = BenchPlace()
        let model = AppModel(backend: backend)
        backend.shell = "sk-test"
        backend.lists = ["ollama": ["qwen3-vl:8b", "qwen3-vl:4b"]]
        await model.refreshPermissions()
        await model.lookForKey()
        await model.board.lookForServers()
        try draw(model, place, "setup-pick")
        place.isSetupClosed = true
        try draw(model, place, "setup-closed")
        place.isSetupClosed = false
        func step(_ service: String?, _ name: String) throws {
            for dark in [false, true] {
                try render(SetupView(model: model, place: place, board: model.board, step: .model, choice: .init(service: service)).font(Bench.body).foregroundStyle(Bench.text),
                           size: CGSize(width: 860, height: 560), dark: dark, name: "bench-setup-\(name)-\(dark ? "dark" : "light")")
            }
        }
        try step("openai", "openai")
        try step("anthropic", "anthropic")
        try step("ollama", "ollama")
        try step("lmstudio", "lmstudio")
        try step(ModelsPage.adding, "server")
        backend.visionError = ProviderError.unauthorized
        model.draft.key = "test-key"
        await model.verifyModel()
        try step(nil, "failed")
        backend.visionError = nil
        await model.verifyModel()
        try step(nil, "ready")
        func voice(_ stage: VoiceStep.Stage?, _ name: String) throws {
            for dark in [false, true] {
                try render(SetupView(model: model, place: place, board: model.board, step: .voice, voiceStage: stage).font(Bench.body).foregroundStyle(Bench.text),
                           size: CGSize(width: 860, height: 560), dark: dark, name: "bench-voice-\(name)-\(dark ? "dark" : "light")")
            }
        }
        model.change { $0.voice = nil }
        try voice(.pick, "pick")
        try voice(.service("deepgram"), "deepgram")
        try voice(.skipped, "skipped-typing")
        backend.macHears = true
        await model.voices.look()
        try voice(.skipped, "skipped-mac")
        backend.macHears = false
        model.voices.turnOff()
        try voice(nil, "off")
        place.page = .home
        place.setup = nil
        backend.grants = .execute
        await model.refreshPermissions()
        try draw(model, place, "home-no-voice")
        backend.grants = [:]
        await model.refreshPermissions()
        await model.voices.use(.openAI)
        try voice(nil, "ready")
        place.setup = nil
        try draw(model, place, "setup-access")
        backend.grants = .execute
        await model.refreshPermissions()
        place.setup = .access
        try draw(model, place, "setup-allowed")
        XCTAssertFalse(backend.permissionCalls.contains { $0.1 }, "drawing asks for nothing")
    }

    func testDrawsTheCardForAKeyThatStoppedWorking() async throws {
        let backend = FakeBackend(grants: .executeAndTalk), place = BenchPlace()
        _ = await connectedModel(backend)
        let model = AppModel(backend: backend)
        model.loadSavedKey()
        await model.refreshPermissions()
        backend.validKeys = []
        await model.checkKeys()
        try draw(model, place, "fix-key")
        place.show(.models)
        try draw(model, place, "settings-refused")
        model.forgetKey()
        place.page = .home
        try draw(model, place, "fix-missing")
        XCTAssertNil(place.setup, "the setup is not walked through again")
    }

    func testWithoutTheMicrophoneTheSessionOpensForTyping() async {
        let model = await connectedModel(FakeBackend(grants: .execute)), delegate = makeDelegate(model)
        await delegate.start(.voice)
        XCTAssertTrue(model.hasLive)
        XCTAssertFalse(model.talking)
        XCTAssertEqual(model.notice, "Microphone access is off. You can still type a request.")
    }

    func testTheShortcutOpensWhatTheUserChose() async {
        let backend = FakeBackend(grants: .executeAndTalk), model = await connectedModel(backend)
        XCTAssertEqual(model.preferredInput, .voice)
        await model.open(.typing)
        XCTAssertEqual(model.preferredInput, .typing, "as the last session was")
        await model.toggleTalk()
        XCTAssertEqual(model.preferredInput, .voice)
        model.change { $0.startIn = .typing }
        XCTAssertEqual(model.preferredInput, .typing)
    }

    func testReopeningRestoresTheSameWindow() {
        let delegate = makeDelegate(AppModel(backend: FakeBackend()))
        delegate.showWorkbench()
        opened[0].minimized = true
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: true))
        XCTAssertEqual(opened.count, 1)
        XCTAssertFalse(opened[0].minimized)
        XCTAssertEqual([opened[0].fronted, activations], [2, 2])
        delegate.showSettings(.models)
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(delegate.place.page, .settings)
    }

    func testComingBackLooksAtPermissionsWithoutAsking() async {
        let backend = FakeBackend(), model = AppModel(backend: backend), delegate = makeDelegate(model)
        delegate.showWorkbench()
        await drainMain()
        backend.grants[.accessibility] = true
        delegate.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: opened[0]))
        while model.permissions[.accessibility] != true { await Task.yield() }
        XCTAssertFalse(backend.permissionCalls.contains { $0.1 })
        XCTAssertEqual(opened[0].fronted, 1)
    }

    func testTheMenuFollowsTheSession() async throws {
        let model = await connectedModel(FakeBackend(grants: .executeAndTalk)), delegate = makeDelegate(model)
        let menu = delegate.makeMenu()
        delegate.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "Start with Voice"))
        XCTAssertEqual(menu.item(withTitle: "End Session")?.isEnabled, false)
        await model.open(.voice)
        delegate.menuNeedsUpdate(menu)
        XCTAssertNotNil(menu.item(withTitle: "Turn the Microphone Off"))
        XCTAssertEqual(menu.item(withTitle: "End Session")?.isEnabled, true)
        let history = try XCTUnwrap(menu.item(withTitle: "Task History…"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(history.action), to: history.target, from: history))
        XCTAssertEqual(delegate.place.page, .tasks)
    }

    func testTheMenuBarIconIsVikiAsATemplate() {
        let image = VikiCloudView.menuBarImage()
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
    }

    func testTheRecordingsFolderIsPrivate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reveal-\(UUID().uuidString)/recordings").path
        defer { try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }
        var url: URL?
        AppDelegate.revealRecordings(at: folder) { url = $0 }
        XCTAssertEqual(url?.path, folder)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int, 0o700)
    }

    // MARK: Pictures

    private let size = CGSize(width: 1180, height: 760)

    private func draw(_ model: AppModel, _ place: BenchPlace, _ name: String) throws {
        for dark in [false, true] {
            try render(Workbench(model: model, place: place), size: size, dark: dark, name: "bench-\(name)-\(dark ? "dark" : "light")")
        }
    }

    func testDrawsHome() async throws {
        let backend = FakeBackend(), place = BenchPlace()
        let model = AppModel(backend: backend)
        await model.refreshPermissions()
        try draw(model, place, "home-first")
        XCTAssertFalse(backend.permissionCalls.contains { $0.1 }, "drawing asks for nothing")
        XCTAssertEqual(backend.visionCalls, 0)
        backend.shell = "sk-test"
        await model.lookForKey()
        try draw(model, place, "home-found")
        place.show(.models)
        try draw(model, place, "settings-found")
        place.page = .tools
        let picture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Support/Assets/\(Tool.chrome.picture).png").standardizedFileURL
        try XCTUnwrap(NSImage(contentsOf: picture), "the app carries the picture").setName(Tool.chrome.picture)
        try draw(model, place, "tools")
        place.page = .tool(Tool.chrome.id)
        XCTAssertEqual(place.title, "Tools")
        XCTAssertEqual(Tool.chrome.state(model.preferences), .planned, "nothing to install before the app can use it")
        try draw(model, place, "tool")
        place.page = .tool(Tool.agents.id)
        XCTAssertEqual(Tool.agents.state(model.preferences), .off, "the user turns it on")
        try draw(model, place, "tool-agents")
        model.change { $0.codingAgents = false }
        place.page = .home
        backend.grants = .executeAndTalk
        model.draft.key = "test-key"
        await model.refreshPermissions()
        try draw(model, place, "home")
        await model.open(.voice)
        place.draft = "Rename the screenshots by date"
        try draw(model, place, "home-running")
    }

    func testDrawsTheAgents() async throws {
        let backend = FakeBackend(grants: .execute), model = await connectedModel(backend), place = BenchPlace(), board = model.agents
        place.page = .agents
        try draw(model, place, "agents-off")
        await board.lookForOpen()
        XCTAssertNil(board.open, "nothing is looked for while it is off")
        XCTAssertEqual(backend.shelf.asked, 0)
        model.change { $0.codingAgents = true }
        func session(_ id: Int, _ app: AgentApp, _ title: String, _ folder: String, _ place: String, _ state: AgentSummary.State, hours: Double) -> AgentSummary {
            AgentSummary(id: "\(app.rawValue):\(id)", app: app, title: title, folder: folder, place: place, state: state, updated: Date().addingTimeInterval(-hours * 3_600))
        }
        backend.shelf.listings = [
            .codex: AgentListing([session(1, .codex, "Fix the login test", "~/code/web", "Codex in a terminal", .working, hours: 0),
                                  session(2, .codex, "Move billing to the new API", "~/code/billing", "Codex in a terminal", .needsApproval, hours: 0.1),
                                  session(3, .codex, "Clean up old jobs", "~/code/jobs", "Codex in ChatGPT", .idle, hours: 1)]),
            .claude: AgentListing([session(4, .claude, "Write the release notes", "~/code/web", "Claude Code in a terminal", .idle, hours: 1)]),
            .orca: AgentListing([session(5, .orca, "Compare the two parsers", "~/code/parser", "Codex chat in Orca", .idle, hours: 80)]),
        ]
        backend.shelf.earlier[.codex] = (0..<60).map { session(100 + $0, .codex, ["Explain the cache", "Rename the settings", "Draft the migration"][$0 % 3], "~/code/web", "Codex, not open", .closed, hours: 20 + 9 * Double($0)) }
        await board.lookForOpen()
        await board.lookForPast(.codex)
        XCTAssertEqual(board.sessions(.codex).count, 53)
        try draw(model, place, "agents")
        await board.lookForPast(.codex, more: true)
        XCTAssertEqual(board.sessions(.codex).count, 63)
        XCTAssertEqual(board.past[.codex]?.hasMore, false)
        XCTAssertEqual(board.sessions(.codex).filter(AgentFilter.active.takes).map(\.title), ["Fix the login test", "Move billing to the new API"])
        XCTAssertEqual(board.sessions(.codex).filter(AgentFilter.open.takes).count, 3)
        XCTAssertEqual(board.sessions(.codex).filter { $0.matches("login web") }.count, 1)
        place.agent = .orca
        try draw(model, place, "agents-orca")

        backend.shelf.talk = AgentConversation([.init(.user, "The login test fails on CI. Fix it."), .init(.action, "Command swift test --filter Login (completed)"),
            .init(.agent, "The test waited for a fixed time. It now waits for the page itself, and passes ten times in a row."), .init(.user, "Good. Run the whole suite."),
            .init(.action, "Command swift test (inProgress)")], canStop: true, opensIn: "ChatGPT")
        await board.read("codex:1")
        let sent = await board.send(" Commit it ", to: "codex:1")
        XCTAssertTrue(sent)
        XCTAssertEqual(backend.shelf.messages, ["codex:1 Commit it"])
        place.page = .agent("codex:1")
        XCTAssertEqual(place.title, "Agents")
        try draw(model, place, "agent")
        backend.shelf.isRefused = true
        let refused = await board.send("More", to: "codex:1")
        XCTAssertFalse(refused, "the words stay in the field")
        XCTAssertEqual(board.news["codex:1"], "Not sent: it is busy.")
    }

    func testDrawsTasks() async throws {
        let model = await connectedModel(FakeBackend(grants: .execute)), place = BenchPlace()
        place.page = .tasks
        try draw(model, place, "tasks-empty")
        let said = [("Rename the screenshots on the Desktop by date", TaskRecord.State.finished, "Finder"), ("Summarize this page", .asked, "Safari"),
                    ("Reply to Sam that Friday works", .stopped, "Mail"), ("Export the slides as PDF", .failed, "Keynote")]
        for (index, entry) in said.enumerated() {
            var task = TaskRecord(started: Date().addingTimeInterval(-Double(index) * 40_000), said: entry.0, state: entry.1, seconds: 8.4)
            let name = model.history.sample(app: entry.2)
            task.note = [nil, "Do you want the comments too?", nil, "The connection to the model was lost."][index]
            task.requests = [.init(id: "1", at: -0.3, message: "Request: \(entry.0)", model: "gpt-6.1-terra", effort: "low", app: entry.2, picture: name,
                                   first: 1.2, commands: [.init(at: 0.9, line: #"["click",620,340]"#, outcome: "sent", receipt: "", took: 0.3),
                                                          .init(at: 1.4, line: #"["type","2026-12-25"]"#, outcome: "sent", receipt: "typed 10 characters", took: 0.8)]),
                             .init(id: "2", at: 2.6, message: "Request: \(entry.0)", model: "gpt-6.1-terra", effort: "low", app: entry.2, picture: name,
                                   first: 3.1, commands: [.init(at: 5.7, line: #"["drag",620,340,200,120]"#, outcome: "sent", receipt: "", took: 1.6),
                                                          .init(at: 7.4, line: #"["key","enter"]"#, outcome: "not sent", receipt: "the window changed", took: 0.1)])]
            task.spent = [TaskSpending(requests: 9, counted: 9, input: 148_210, cached: 121_600, output: 1_904, dollars: 0.0842), nil,
                          TaskSpending(requests: 3, counted: 2, input: 30_400, output: 620, dollars: 0.0312),
                          TaskSpending(requests: 2, counted: 2, input: 11_020, output: 310, dollars: nil)][index]
            task.requests[0].spent = task.spent
            model.history.update(task)
        }
        XCTAssertEqual(model.history.tasks.count, 4)
        try draw(model, place, "tasks")
        let first = try XCTUnwrap(model.history.tasks.first { $0.app == "Finder" })
        place.page = .task(first.id)
        try draw(model, place, "task-commands")
        place.tab = .prompts
        try draw(model, place, "task-prompts")
        place.tab = .commands
        place.page = .task(try XCTUnwrap(model.history.tasks.first { $0.app == "Keynote" }).id)
        try draw(model, place, "task-failed")
    }

    func testRunningATaskAgainKeepsTheDraft() async {
        let model = await connectedModel(FakeBackend(grants: .execute)), delegate = makeDelegate(model)
        delegate.place.draft = "Something else"
        await delegate.start(.typing, words: "Open Notes")
        XCTAssertEqual(delegate.place.draft, "Something else")
    }

    func testLooksForAnUpdateOnlyWhenWanted() async {
        let backend = FakeBackend(), model = AppModel(backend: backend), delegate = makeDelegate(model)
        model.change { $0.checkForUpdates = false }
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        await drainMain()
        XCTAssertEqual(backend.releaseCalls, 0)
        model.change { $0.checkForUpdates = true }
        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        await drainMain()
        XCTAssertEqual(backend.releaseCalls, 1)
    }

    func testDrawsSettings() async throws {
        let backend = FakeBackend(grants: .execute)
        let model = await connectedModel(backend), place = BenchPlace()
        await model.refreshPermissions()
        for page in SettingsPage.allCases {
            place.show(page)
            try draw(model, place, "settings-\(page.rawValue.prefix(5).lowercased())")
        }
        let old = AppModel(backend: backend, version: "0.2.1")
        backend.release = Release(tag: "v0.3.0")
        await old.updates.look()
        place.show(.general)
        try draw(old, place, "settings-update")
        backend.lists = ["ollama": ["qwen3-vl:8b", "qwen3-vl:4b"]]
        backend.saveKey("k", for: .anthropic)
        model.board.refresh()
        await model.board.lookForServers()
        await model.board.listAll()
        backend.visionError = ProviderError.visionCheckFailed("the click missed the marker")
        await model.board.use(.init(service: .ollama, model: .init(id: "qwen3-vl:4b")))
        place.show(.models)
        for (name, opened, choosing) in [("choose", nil, true), ("claude", "anthropic", false), ("gemini", "gemini", false), ("ollama", "ollama", false),
                                         ("studio", "lmstudio", false), ("add", ModelsPage.adding, false)] as [(String, String?, Bool)] {
            try render(SettingsView(model: model, place: place, opened: opened, choosing: choosing).font(Bench.body).foregroundStyle(Bench.text)
                .background(Bench.background), size: CGSize(width: 1000, height: 1150), dark: true, name: "bench-models-\(name)")
        }
        for dark in [false, true] {
            try render(SettingsView(model: model, place: place, editsFile: true).background(Bench.background), size: size, dark: dark,
                       name: "bench-settings-json-\(dark)")
            try render(SettingsView(model: model, place: place, search: "key").background(Bench.background), size: size, dark: dark,
                       name: "bench-settings-search-\(dark)")
        }
    }
}

private extension TaskHistory {
    /// A plain picture of the size the engine sends.
    func sample(app: String) -> String {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        keep(bitmap.representation(using: .jpeg, properties: [:])!, name: app + ".jpg")
        return app + ".jpg"
    }
}

/// Records what would happen on screen without ordering anything in.
private final class FakeWindow: NSWindow {
    var fronted = 0
    var minimized = false

    override var isMiniaturized: Bool { minimized }
    override func deminiaturize(_ sender: Any?) { minimized = false }
    override func makeKeyAndOrderFront(_ sender: Any?) { fronted += 1 }
}
