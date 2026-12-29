import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopStepTests {
    private func read(_ text: String) throws -> DesktopStep {
        try JSONDecoder().decode(DesktopStep.self, from: Data(text.utf8))
    }

    @Test internal func acceptsAllObservedCommandNames() throws {
        let examples = [
            "move": "1,2", "click": "1,2", "drag": "1,2,3,4", "scroll": "1,2,3,4",
            "press": "\"tab\"", "hotkey": "\"missionControl\"", "hold": "\"shift\"", "release": "",
            "text": "\"hello\"", "sleep": "20", "wait": "40.5", "stop": "", "hangup": "",
            "inspect": "3,2", "box": "1,2,3,4", "fill": "1,2,3,4", "platter": "1,2,3,4",
            "arc": "1,2,3,4,5,6", "polyline": "1,2,3,4", "label": "1,2,\"here\"",
            "circle": "1,2,3,4", "rect": "1,2,3,4", "line": "1,2,3,4", "arrow": "1,2,3,4", "canvas": "1",
            "ink": "1,2,3,4", "canvasList": "", "clearAnnotations": "", "angle": "45",
            "confirm": "2000,3,4,\"ok?\"", "note": "2", "activate": "1", "dismiss": "1", "finish": ""
        ]
        #expect(examples.count == 34)
        for (name, args) in examples {
            let suffix = args.isEmpty ? "" : "," + args
            _ = try read("[\"" + name + "\"" + suffix + "]")
        }
    }

    @Test internal func invalidCommandsCannotReachTheHost() {
        for line in [#"["polyline",1,2,3]"#, #"["hotkey","cmd+"]"#, #"["scroll",1,2,0,0]"#,
                     #"["canvas",-1]"#, #"["ink",1,2]"#, #"["label",2,3,""]"#, #"["sleep",0]"#,
                     #"["angle",361]"#, #"["confirm","continue?"]"#, #"["confirm",0,1,2,"x"]"#,
                     #"["note",0]"#, #"["move",1,2,0]"#, #"["wait",-0.5]"#, #"["hangup",1]"#,
                     #"["circle",1,2,3,4,{"color":"blurple"}]"#, #"["line",1,2,3,4,{"width":0}]"#] {
            #expect(throws: (any Error).self) { try read(line) }
        }
    }

    @Test internal func readsCommandsForCodingAgents() throws {
        #expect(try read(#"["agents"]"#) == .agent(.list))
        #expect(try read(#"["agents","codex:1a2b3c4d","claude:5f878ff9"]"#) == .agent(.read(["codex:1a2b3c4d", "claude:5f878ff9"])))
        #expect(try read(#"["agentSend","claude:1a2b3c4d","跑一下测试\n再提交"]"#) == .agent(.send(ref: "claude:1a2b3c4d", words: "跑一下测试\n再提交")))
        #expect(try read(#"["agentStart","codex","Fix the login"]"#) == .agent(.start(app: "codex", task: "Fix the login", folder: nil)))
        #expect(try read(#"["agentStart","claude","Fix it","~/code/app"]"#) == .agent(.start(app: "claude", task: "Fix it", folder: "~/code/app")))
        let stop = try read(#"["agentStop","codex:1a2b3c4d"]"#)
        #expect(stop == .agent(.stop("codex:1a2b3c4d")))
        #expect(!stop.isInput && !stop.usesCoordinates)
        for line in [#"["agentSend","codex:1a2b3c4d"]"#, #"["agentSend","codex:1a2b3c4d",""]"#, #"["agentStop"]"#, #"["agents",3]"#] {
            #expect(throws: (any Error).self) { try read(line) }
        }
    }

    @Test internal func readsTimedAndStyledForms() throws {
        #expect(try read(#"["wait",12.25]"#) == .wait(12.25))
        #expect(try read(#"["move",5,6,400]"#) == .glide(try point(5, 6), 400))
        #expect(try read(#"["confirm",1500,7,8,"Delete the file"]"#)
                == .confirm(1500, try point(7, 8), "Delete the file"))
        #expect(try read(#"["note",3]"#) == .unnote(3))
        #expect(try read(#"["hotkey","missionControl"]"#) == .hotkey("missionControl"))
        let pen = DesktopStep.Pen(color: "red", fill: "#00FF0080", width: 3)
        #expect(try read(##"["circle",1,2,3,4,{"color":"red","fill":"#00FF0080","width":3}]"##)
            == .mark("circle", try point(1, 2), try point(3, 4), pen))
    }

    private func point(_ horizontal: Int, _ vertical: Int) throws -> DesktopStep.Point {
        guard case .pointer(_, let point) = try read("[\"click\",\(horizontal),\(vertical)]") else {
            throw DesktopReply.Failure.invalid
        }
        return point
    }
}
