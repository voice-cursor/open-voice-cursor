import Testing
@testable import LiveExecution

internal struct DesktopSessionPolicyTests {
    @Test internal func takeoverNeverEndsSharing() {
        var live = DesktopSessionPolicy()
        #expect(live.handle(.pointer, at: .zero) == .listen)
        for input in [DesktopSessionPolicy.Input.manual, .escape] {
            #expect(live.handle(input, at: .seconds(5)) == .interrupt)
        }
        #expect(live.handle(.pointer, at: .seconds(6)) == .listen)
        #expect(live.handle(.hangUp, at: .seconds(7)) == .end)
    }

    @Test internal func doubleEscapeStopsTaskButKeepsSharing() {
        var live = DesktopSessionPolicy()
        #expect(live.handle(.escape, at: .zero) == .interrupt)
        #expect(live.handle(.escape, at: .seconds(2)) == .interrupt)
        #expect(live.handle(.manual, at: .milliseconds(2050)) == .interrupt)
        #expect(live.handle(.escape, at: .milliseconds(2100)) == .interrupt)
        #expect(live.handle(.pointer, at: .milliseconds(2120)) == .listen)
        #expect(live.handle(.escape, at: .milliseconds(3100)) == .stopTask)
    }
}
