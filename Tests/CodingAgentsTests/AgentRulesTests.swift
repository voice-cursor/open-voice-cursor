import Foundation
import Testing
@testable import CodingAgents

func session(_ app: AgentApp = .codex, _ id: String = "01a2bfd2-c85c-7282-8ec9-8d0bc1b26852", status: AgentSession.Status = .idle,
             host: AgentSession.Host = .service, title: String = "Fix login") -> AgentSession {
    AgentSession(app: app, id: id, title: title, folder: "/work/app", status: status, host: host, started: Date(timeIntervalSince1970: 0))
}

struct AgentRulesTests {
    @Test func aRefNamesExactlyOneSession() {
        let one = session(), other = session(.claude, "e1e3ca41-7730-4deb-b7d2-8705bbe3121e"), twin = session(.codex, "77777777-c85c-7282-8ec9-8d0bc1b26852")
        #expect(one.ref == "codex:c1b26852" && other.ref == "claude:e1e3ca41")
        #expect(AgentRules.find("codex:C1B26852 ", in: [one, other]) == .one(one))
        #expect(AgentRules.find("claude:c1b26852", in: [one, other]) == .none)
        #expect(AgentRules.find("e1e3ca41-7730", in: [one, other]) == .one(other))
        #expect(AgentRules.find("c1b2", in: [one, other]) == .none, "too short to be sure")
        #expect(AgentRules.find("codex:c1b26852", in: [one, twin]) == .several([one, twin]))
        #expect(AgentRules.find("codex:" + one.id, in: [one, twin]) == .one(one))
    }

    @Test func nothingIsSentToASessionThatMayWaitForAnApproval() {
        for status in [AgentSession.Status.waitingForApproval, .unknown] { #expect(AgentRules.refusal(for: session(status: status)) != nil) }
        for status in [AgentSession.Status.working, .idle, .waitingForAnswer, .closed] { #expect(AgentRules.refusal(for: session(status: status)) == nil) }
    }

    @Test func onlySessionsThatCanBeStoppedAreStopped() {
        #expect(AgentRules.stopRefusal(for: session()) == nil)
        #expect(AgentRules.stopRefusal(for: session(.claude, host: .background)) == nil)
        #expect(AgentRules.stopRefusal(for: session(host: .program("Orca")))?.contains("Codex in Orca") == true)
        #expect(AgentRules.stopRefusal(for: session(.claude, host: .terminal)) != nil)
    }

    @Test func secretsStayOnThisMac() {
        let text = AgentText.clean("use sk-abcdefghijklmnop and password=hunter2 now", limit: 200)
        #expect(text == "use [hidden] and [hidden] now")
        let long = AgentText.clean(String(repeating: "a", count: 100) + "END", limit: 30)
        #expect(long.count == 33 && long.hasSuffix("END"))
    }

    @Test func aReadingKeepsTheLastAnswerWhole() {
        let answer = String(repeating: "x", count: 3_000)
        let text = AgentText.reading(AgentReading(entries: [.init(speaker: .user, text: "Go"), .init(speaker: .agent, text: answer), .init(speaker: .action, text: "Bash ls")]),
                                     of: session(status: .waitingForApproval))
        #expect(text.contains("agent: \(answer)\n") && text.contains("user: Go\n"))
        #expect(text.hasSuffix("Waits for approval: of something its own window shows"))
        #expect(AgentText.list([], notes: ["Codex could not be read."]).hasSuffix("(none open)\nCodex could not be read."))
    }

    @Test func aRefNamesItsComputer() {
        let here = session(), there = session().on("devbox", home: "/work"), both = [here, there]
        #expect(there.ref == "codex:c1b26852@devbox" && there.folder == "devbox:~/app" && there.place == "Codex in a terminal on devbox")
        #expect(AgentRules.find("codex:c1b26852@DevBox", in: both) == .one(there))
        #expect(AgentRules.find("codex:c1b26852", in: both) == .one(here))
        #expect(AgentRules.find("c1b26852@other", in: both) == .none)
        #expect(AgentRules.computer(of: "claude:e1e3ca41@me@10.0.0.2") == "me@10.0.0.2")
        #expect(session().on("devbox", home: "/wo").folder == "devbox:/work/app")
    }

    @Test func aFolderCanBeOnAnotherComputer() {
        #expect(AgentRules.place("devbox:~/app", among: ["devbox"]) == ("devbox", "~/app"))
        #expect(AgentRules.place("devbox:", among: ["devbox"]) == ("devbox", "~"))
        #expect(AgentRules.place("other:~/app", among: ["devbox"]) == (nil, "other:~/app"))
    }

    @Test func aComputersNameIsNeverAnOption() {
        #expect(AgentRules.host(" ssh me@devbox.local ") == "me@devbox.local")
        for typed in ["", "-oProxyCommand=x", "ssh -v devbox", "a b", "a;b", "$(x)"] { #expect(AgentRules.host(typed) == nil) }
    }
}
