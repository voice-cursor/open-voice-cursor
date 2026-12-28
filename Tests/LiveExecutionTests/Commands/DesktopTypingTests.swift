import Testing
@testable import LiveExecution

internal struct DesktopTypingTests {
    @Test internal func emitsOnlyStableGraphemesAndEndsOnce() throws {
        var sequence = DesktopTyping()
        try sequence.begin(4)
        #expect(try sequence.append("Ae", id: 4) == "A")
        #expect(try sequence.append("\u{301}B", id: 4) == "e\u{301}")
        #expect(try sequence.finish(4) == "B")
        #expect(throws: DesktopReply.Failure.self) { try sequence.finish(4) }
        #expect(throws: DesktopReply.Failure.self) { try sequence.begin(4) }
    }

    @Test internal func refusesStaleIDsAndEmbeddedControl() throws {
        var sequence = DesktopTyping()
        try sequence.begin(1)
        #expect(throws: DesktopReply.Failure.self) { try sequence.append("x", id: 2) }
        #expect(throws: DesktopReply.Failure.self) { try sequence.append("\n", id: 1) }
        #expect(throws: DesktopReply.Failure.self) { try sequence.finish(1) }
    }
}
