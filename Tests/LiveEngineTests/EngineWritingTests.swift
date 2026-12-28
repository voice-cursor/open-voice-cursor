import Testing
@testable import LiveEngine

/// While the user writes to the session, none of its input may be sent.
@MainActor struct EngineWritingTests {
    @Test func nothingIsSentWhileTheUserWrites() {
        EngineDesktopInput.isUserWriting = true
        defer { EngineDesktopInput.isUserWriting = false }
        #expect(!EngineDesktopInput.handsOff)
    }
}
