import Testing
@testable import LiveExecution

internal struct DesktopSessionPolicyTests {
    @Test internal func desktopLifetimeDoesNotDependOnElapsedTime() {
        let live = DesktopSessionPolicy(.continuous)
        for seconds in [0, 89, 90, 91, 3_600, 86_400] {
            #expect(live.tick(elapsed: .seconds(seconds), taskAge: nil) == .listen)
        }
        #expect(live.tick(elapsed: .seconds(100), taskAge: .seconds(45)) == .listen)
        #expect(live.tick(elapsed: .seconds(101), taskAge: nil) == .listen)
    }

    @Test internal func takeoverNeverEndsSharing() {
        var live = DesktopSessionPolicy(.continuous)
        #expect(live.handle(.pointer, at: .zero) == .listen)
        for input in [DesktopSessionPolicy.Input.movingDuringAction, .manual, .escape, .focusChanged] {
            #expect(live.handle(input, at: .seconds(5)) == .interrupt)
        }
        #expect(live.handle(.pointer, at: .seconds(6)) == .listen)
        #expect(live.handle(.hangUp, at: .seconds(7)) == .end)
    }

    @Test internal func doubleEscapeStopsTaskButKeepsSharing() {
        var live = DesktopSessionPolicy(.continuous)
        #expect(live.handle(.escape, at: .zero) == .interrupt)
        #expect(live.handle(.escape, at: .seconds(2)) == .interrupt)
        #expect(live.handle(.manual, at: .milliseconds(2050)) == .interrupt)
        #expect(live.handle(.escape, at: .milliseconds(2100)) == .interrupt)
        #expect(live.handle(.pointer, at: .milliseconds(2120)) == .listen)
        #expect(live.handle(.escape, at: .milliseconds(3100)) == .stopTask)
    }

    @Test internal func isolatedCaptureStillStopsOnInterference() {
        var isolated = DesktopSessionPolicy(.bounded)
        #expect(isolated.handle(.pointer, at: .zero) == .end)
        #expect(isolated.handle(.escape, at: .zero) == .end)
        #expect(isolated.tick(elapsed: .seconds(90), taskAge: nil) == .end)
        #expect(isolated.tick(elapsed: .seconds(49), taskAge: .seconds(45)) == .end)
    }
}
