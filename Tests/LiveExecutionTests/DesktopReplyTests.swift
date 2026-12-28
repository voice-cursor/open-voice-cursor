import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopReplyTests {
    @Test internal func recallDoesNotTakeCoordinates() throws {
        let decoder = JSONDecoder()
        let request = try decoder.decode(DesktopStep.self, from: Data(#"["recall"]"#.utf8))
        #expect(request == .recall)
        #expect(request.name == "recall")
        #expect(throws: DesktopReply.Failure.self) {
            try decoder.decode(DesktopStep.self, from: Data(#"["recall",2,3]"#.utf8))
        }
    }

    @Test internal func pageActionsNameAnElementOfThePageThatWasRead() throws {
        let decoder = JSONDecoder()
        let click = try decoder.decode(DesktopStep.self, from: Data(#"["pageClick",12]"#.utf8))
        #expect(click == .pageClick(12))
        let fill = try decoder.decode(DesktopStep.self, from: Data(#"["pageFill",3,"周会提纲"]"#.utf8))
        #expect(fill == .pageFill(3, "周会提纲"))
        // They change the page, so the loop looks again after them, and they aim at no pixel.
        #expect(click.isInput && fill.isInput)
        #expect(!click.usesCoordinates && !fill.usesCoordinates)
        #expect(throws: DesktopReply.Failure.self) {
            try decoder.decode(DesktopStep.self, from: Data(#"["pageClick",-1]"#.utf8))
        }
        #expect(throws: (any Error).self) {
            try decoder.decode(DesktopStep.self, from: Data(#"["pageFill","name","text"]"#.utf8))
        }
    }

    private let start = #"{"type":"response.created","response":{"id":"r","model":"gpt-6.1-terra"}}"#
    private let end = #"{"type":"response.completed","response":{"id":"r","status":"completed"}}"#

    private func delta(_ text: String, id: String = "m") throws -> String {
        let values = ["type": "response.output_text.delta", "item_id": id, "response_id": "r", "delta": text]
        return try #require(String(data: try JSONEncoder().encode(values), encoding: .utf8))
    }

    private func item(_ name: String, index: Int, end: Bool = false) -> String {
        let state = end ? "completed" : "in_progress"
        let suffix = end ? "done" : "added"
        return """
        {"type":"response.output_item.\(suffix)","output_index":\(index),"response_id":"r",
         "item":{"type":"message","role":"assistant","status":"\(state)","id":"\(name)"}}
        """
    }

    private func finish(_ name: String) -> String {
        #"{"type":"response.output_text.done","item_id":"\#(name)","response_id":"r"}"#
    }

    @Test internal func separateMessagesInOneResponseDeliverExactlyOnce() throws {
        var reply = DesktopReply()
        _ = try reply.read(start)
        _ = try reply.read(item("m", index: 0))
        _ = try reply.read(delta(#"["click",12,34]"#))
        #expect(try reply.read(finish("m")).map(\.name) == ["click"])
        #expect(try reply.read(item("m", index: 0, end: true)).isEmpty)
        _ = try reply.read(item("n", index: 1))
        _ = try reply.read(delta(#"["done"]"#, id: "n"))
        #expect(try reply.read(finish("n")) == [.done])
        _ = try reply.read(item("n", index: 1, end: true))
        _ = try reply.read(end)
        #expect(reply.completedID == "r")
    }

    @Test internal func rejectsOverlapsReplaysAndForeignEvents() throws {
        var reply = DesktopReply()
        _ = try reply.read(start)
        _ = try reply.read(item("m", index: 0))
        _ = try reply.read(delta(#"["observe"]"#))
        for message in [item("n", index: 1), item("m", index: 0, end: true), end] {
            var copy = reply
            #expect(throws: DesktopReply.Failure.self) { try copy.read(message) }
        }
        _ = try reply.read(finish("m"))
        _ = try reply.read(item("m", index: 0, end: true))
        let other = item("n", index: 1).replacingOccurrences(of: #""response_id":"r""#, with: #""response_id":"x""#)
        for message in [other, item("m", index: 1), item("n", index: 3), try delta("x", id: "n")] {
            var copy = reply
            #expect(throws: DesktopReply.Failure.self) { try copy.read(message) }
        }
    }

    @Test internal func skipsReasoningWithoutExecutingAnyOfItsText() throws {
        var reply = DesktopReply()
        _ = try reply.read(start)
        let added = """
        {"type":"response.output_item.added","response_id":"r","output_index":0,
         "item":{"id":"rs","type":"reasoning"}}
        """
        _ = try reply.read(added)
        var invalid = reply
        let forged = try delta("[\"key\",\"a\"]\n", id: "rs")
        #expect(throws: DesktopReply.Failure.self) { try invalid.read(forged) }
        _ = try reply.read(added.replacingOccurrences(of: "added", with: "done"))
        _ = try reply.read(item("m", index: 1))
        #expect(try reply.read(delta("[\"observe\"]\n")) == [.observe])
        _ = try reply.read(finish("m"))
        _ = try reply.read(item("m", index: 1, end: true))
        _ = try reply.read(end)
        #expect(reply.completedID == "r")
    }

    @Test internal func streamsBeforeCompletionWithoutReplayingText() throws {
        var reply = DesktopReply()
        #expect(try reply.read(start).isEmpty)
        #expect(try reply.read(delta("[\"open\",\"org.")).isEmpty)
        let ready = try reply.read(delta("demo\"]\n[\"key\",\"cmd+l\"]\n[\"write\",\"天气\"]"))
        #expect(ready == [.open("org.demo"), .key("cmd+l")])
        let final = #"{"type":"response.output_text.done","item_id":"m","response_id":"r"}"#
        #expect(try reply.read(final) == [.write("天气")])
        #expect(try reply.read(end).isEmpty)
        #expect(reply.completedID == "r")
        #expect(throws: (any Error).self) { try reply.read(end) }
    }

    @Test internal func rejectsOtherResponsesAndMissingParts() throws {
        for failure in [
            #"{"type":"response.output_text.delta","response_id":"x","item_id":"m","delta":"x"}"#,
            #"{"type":"response.failed"}"#, #"{"type":"response.incomplete"}"#,
            #"{"type":"response.created","response":{"id":"x"}}"#, try delta("]", id: "other")
        ] {
            var reply = DesktopReply()
            _ = try reply.read(start)
            _ = try reply.read(delta("["))
            #expect(throws: (any Error).self) { try reply.read(failure) }
        }
    }

    @Test internal func neverExecutesTruncatedOrOversizedResponses() throws {
        let oversized = String(repeating: "x", count: DesktopReply.maximumResponseBytes + 1)
        for text in ["click 2 3", "[\"click\",1", oversized] {
            var reply = DesktopReply()
            _ = try reply.read(start)
            #expect(throws: (any Error).self) {
                _ = try reply.read(delta(text))
                _ = try reply.read(end)
            }
        }
    }

    @Test internal func acceptsStreamingOutputAcrossOldBatchBoundary() throws {
        var reply = DesktopReply()
        _ = try reply.read(start)
        let actions = try reply.read(delta(String(repeating: "[\"observe\"]\n", count: 33)))
        #expect(actions.count == 33)
        let multiline = try JSONDecoder().decode(DesktopStep.self, from: Data(#"["write","abc\n"]"#.utf8))
        #expect(multiline == .write("abc\n"))
    }

    @Test internal func rejectsDangerousAndMalformedInputs() {
        for line in [
            #"["write","abc\u0000"]"#, #"["open","/tmp/Evil"]"#,
            #"["open","app://link"]"#, #"["click",-1,2]"#, #"["click",1,2,3]"#, #"["wait",-1]"#,
            #"["shell","x"]"#, #"["write",""]"#, #"["scroll",5,3,0]"#
        ] {
            #expect(throws: (any Error).self) { try JSONDecoder().decode(DesktopStep.self, from: Data(line.utf8)) }
        }
    }

    @Test internal func decodesGenericActions() throws {
        let lines = [
            #"["click",10,20]"#, #"["double",21,32]"#, #"["context",7,13]"#, #"["move",50,60]"#,
            #"["drag",21,14,7,18]"#, #"["scroll",10,50,-5]"#, #"["wait",200.5]"#, #"["apps"]"#,
            #"["inspect",20,80]"#, #"["note","fact"]"#, #"["ask","which?"]"#, #"["answer","ok"]"#, #"["unfinished","no export"]"#,
            #"["done"]"#, #"["cancel"]"#
        ]
        let actions = try lines.map { try JSONDecoder().decode(DesktopStep.self, from: Data($0.utf8)) }
        #expect(actions.map(\.name) == [
            "click", "double", "context", "move", "drag", "scroll", "wait", "apps",
            "inspect", "note", "ask", "answer", "unfinished", "done", "cancel"
        ])
    }
}

extension DesktopReplyTests {
    @Test internal func streamsTypedCommandsAndRejectsUnknownModifiers() throws {
        var reply = DesktopReply()
        _ = try reply.read(start)
        let lines = [
            #"["hold","shift"]"#, #"["release"]"#, #"["begin",3]"#, #"["delta",3,"word"]"#,
            #"["ready",3]"#, #"["circle",1,2,3,4]"#, #"["clearAnnotations"]"#, #"["confirm",2000,1,2,"continue?"]"#
        ]
        let steps = try reply.read(delta(lines.joined(separator: "\n") + "\n"))
        #expect(steps.map(\.name) == ["hold", "release", "begin", "delta", "ready", "circle",
                                     "clearAnnotations", "confirm"])
        let decoder = JSONDecoder()
        let held = try decoder.decode(DesktopStep.self, from: Data(#"["hold","cmd"]"#.utf8))
        let enter = try decoder.decode(DesktopStep.self, from: Data(#"["hold","enter"]"#.utf8))
        let released = try decoder.decode(DesktopStep.self, from: Data(#"["release","return"]"#.utf8))
        #expect(held == .hold("cmd"))
        #expect(enter == .hold("return"))
        #expect(released == .lift("return"))
        #expect(throws: DesktopReply.Failure.self) {
            try decoder.decode(DesktopStep.self, from: Data(#"["hold","cmd+return"]"#.utf8))
        }
    }
}

extension DesktopReplyTests {
    @Test internal func localDisplayDoesNotEscalateOrdinaryPunctuation() {
        for answer in ["Friday at 14:00", "Status: ready", "Horário: 09:30", "会面时间：10:30"] {
            #expect(!DesktopReply.requiresDisplayReview(answer))
        }
    }

    @Test internal func localAnswersStillProtectPossibleDisclosures() {
        for answer in ["123456", "12-34-56", "a@example.test", "https://example.test", "/tmp/report",
                       "x:\u{202e}abc", "abc:def", String(repeating: "a", count: 30)] {
            #expect(DesktopReply.requiresDisplayReview(answer))
        }
    }
}
