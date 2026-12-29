import Foundation
import Testing
@testable import CodingAgents

/// A computer whose home, `codex`, `claude` and `ssh` are made up. The false `ssh` runs the command on this Mac, as a
/// real one does on the other, so the quoting is tried for real and nothing leaves the Mac.
struct FakeComputer {
    let folder: URL
    var home: URL { folder.appendingPathComponent("home") }

    init(claude: String = "exit 1", codex: String = "exit 1", ssh: String? = nil) throws {
        folder = URL(fileURLWithPath: "/tmp/ovc-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("home/.local/bin"), withIntermediateDirectories: true)
        let far = "while [ \"$1\" != -- ]; do shift; done; export HOME='\(folder.path)/home' SHELL=/bin/sh PATH=/usr/bin:/bin; unset CLAUDE_CONFIG_DIR CODEX_HOME; echo welcome; exec /bin/sh -c \"$3\""
        for (name, script) in ["claude": claude, "codex": codex, "ssh": ssh ?? far] {
            let file = folder.appendingPathComponent("home/.local/bin/\(name)")
            try ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
    }

    func computer(_ host: String? = nil) -> Computer {
        let programs = home.appendingPathComponent(".local/bin")
        return Computer(programs: Programs(path: programs.path + ":/usr/bin:/bin"), host: host, connections: folder.path, ssh: programs.appendingPathComponent("ssh"))
    }

    func write(_ text: String, to path: String) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

struct ComputerTests {
    @Test func whatIsSentArrivesAsItWasWritten() async throws {
        let place = try FakeComputer()
        defer { place.remove() }
        let words = "it's \"$HOME\" `ls` \\n \\\\ $(id); 你好\nsecond line"
        for host in [nil, "devbox"] {
            let answer = try await place.computer(host).run(#"printf '%s|%s' "$1" "$2""#, [words, "-x"], seconds: 5)
            #expect(answer.text == words + "|-x", "and without what the login shell said")
        }
        #expect(try await place.computer("devbox").folder("~/.local") .hasSuffix(place.home.path + "/.local"))
        await #expect(throws: AgentFailure("There is no folder at ~/none on devbox.")) { try await place.computer("devbox").folder("~/none") }
    }

    @Test func saysWhyAComputerCannotBeReached() async throws {
        for (said, reason) in ["me@devbox: Permission denied (publickey).": "without a password", "Host key verification failed.": "Run ssh devbox once",
                               "ssh: Could not resolve hostname devbox": "no computer with this name", "Operation timed out": "off or on another network"] {
            let place = try FakeComputer(ssh: "echo '\(said)' >&2; exit 255")
            defer { place.remove() }
            do {
                _ = try await place.computer("devbox").run(":", seconds: 5)
                Issue.record("it was not reached")
            } catch { #expect((error as? AgentFailure)?.message.contains(reason) == true) }
        }
    }

    /// The whole way of a message to Claude Code on another computer, and back out of its record.
    @Test func findsReadsAndWritesClaudeCodeElsewhere() async throws {
        let place = try FakeComputer(claude: #"""
            case "$1" in
            agents) printf '[\n{"sessionId":"e1e3ca41-7730","pid":12,"cwd":"%s/api","name":"api","status":"idle","kind":"interactive","startedAt":1000}\n]' "$HOME";;
            mcp) count=0
              while read -r line; do
                case "$line" in *notifications*) continue;; esac
                count=$((count + 1))
                case "$line" in *SendMessage*) printf '%s\n' '{"type":"user","origin":{"kind":"peer","body":"Run the tests\n\n(The user said this to Open Voice Cursor, which passes it on. Answer in this session.)"}}' >>"$HOME/.claude/projects/api/e1e3ca41-7730.jsonl";; esac
                printf '%s\n' "{\"id\":$count,\"result\":{\"content\":[{\"text\":\"{\\\"success\\\":true}\"}]}}"
              done;;
            esac
            """#)
        defer { place.remove() }
        try place.write("{\"sessionId\":\"e1e3ca41-7730\",\n\"pid\":12,\"messagingSocketPath\":\"/run/12.sock\",\"updatedAt\":5000}", to: ".claude/sessions/12.json")
        try place.write(#"{"type":"assistant","message":{"content":[{"type":"text","text":"All done."}]}}"# + "\n", to: ".claude/projects/api/e1e3ca41-7730.jsonl")
        let claude = ClaudeCode(computer: place.computer("devbox"), mailbox: ClaudeMailbox())
        let session = try #require(try await claude.list().first)
        #expect(session.ref == "claude:e1e3ca41@devbox" && session.folder == "devbox:~/api" && session.mailbox == "/run/12.sock")
        #expect(session.updated == Date(timeIntervalSince1970: 5))
        #expect(try await claude.read(session).entries == [.init(speaker: .agent, text: "All done.")])
        #expect(try await claude.send("Run the tests", to: session) == .arrived)
        #expect(try await claude.read(session).entries.last?.speaker == .user)
    }

    @Test func aComputerWithoutAgentsHasNoSessions() async throws {
        let place = try FakeComputer()
        defer { place.remove() }
        #expect(try await ClaudeCode(computer: place.computer("devbox"), mailbox: ClaudeMailbox()).list().isEmpty)
        #expect(try await Codex(computer: place.computer("devbox")).list(own: []).isEmpty)
    }
}
