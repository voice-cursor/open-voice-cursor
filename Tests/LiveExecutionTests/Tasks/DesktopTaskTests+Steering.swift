import Testing
@testable import LiveExecution

extension DesktopTaskTests {
    @Test internal func aNewBurstRetainsTaskAndInvalidatesLateCompletion() throws {
        var state = DesktopTask()
        #expect(state.onset == .fresh)
        state.begin("first")
        let earlier = try #require(state.current)
        state.beginRevision()
        #expect(state.onset == .steer)
        #expect(state.current?.id == earlier.id)
        let late = state.finish(ifCurrent: earlier)
        #expect(!late)
        #expect(state.queued.isEmpty)
        let next = try #require(state.current)
        state.revise("corrected")
        let superseded = state.finish(ifCurrent: next)
        #expect(!superseded)
        state.pause()
        #expect(state.onset == .fresh)
        #expect(state.queued.last?.id == earlier.id)
    }
}
