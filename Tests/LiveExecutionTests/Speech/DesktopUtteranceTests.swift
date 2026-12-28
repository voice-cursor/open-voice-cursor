import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopUtteranceTests {
    @Test internal func aPauseBeforeTheTranscriptContinuesTheInstruction() {
        var utterance = DesktopUtterance()
        utterance.decode("open calculator")
        let ended = utterance.end()
        #expect(ended)
        let resumed = utterance.resume()
        #expect(resumed)
        let early = utterance.end()
        #expect(!early)
        // The recognizer delivers the whole instruction again, the part before the pause included.
        utterance.decode("open calculator\nand press seven")
        #expect(utterance.hearing.words == ["open", "calculator", "and", "press", "seven"])
        #expect(utterance.hearing.text == "open calculator and press seven")
        let closed = utterance.end()
        #expect(closed)
    }

    @Test internal func speechDuringTheTaskIsAFurtherLineOfIt() {
        var utterance = DesktopUtterance()
        utterance.decode("Open Calculator")
        utterance.confirm("Open Calculator.")
        #expect(utterance.hearing.confirmed)
        let resumed = utterance.resume()
        #expect(resumed)
        #expect(!utterance.hearing.ended)
        #expect(!utterance.hearing.confirmed)
        utterance.decode("no stop")
        #expect(utterance.hearing.text == "Open Calculator.\nno stop")
        utterance.confirm("No, stop.")
        #expect(utterance.hearing.text == "Open Calculator.\nNo, stop.")
        #expect(utterance.hearing.confirmed)
        // The late-transcript fallback confirms the text already heard: it is not joined twice.
        utterance.confirm(utterance.hearing.text)
        #expect(utterance.hearing.text == "Open Calculator.\nNo, stop.")
    }

    @Test internal func aNoiseDuringTheTaskLeavesTheInstructionWhole() {
        var utterance = DesktopUtterance(typed: "Open Calculator.")
        let resumed = utterance.resume()
        #expect(resumed)
        utterance.forget()
        #expect(utterance.hearing.confirmed)
        #expect(utterance.hearing.text == "Open Calculator.")
    }

    @Test internal func nothingHeardCannotBeResumed() {
        var utterance = DesktopUtterance()
        let resumed = utterance.resume()
        #expect(!resumed)
    }
}
