import Testing
@testable import LiveExecution

internal struct DesktopRecoveryTests {
    @Test internal func whatTheModelCanLookAtAgainNeverEndsTheTask() {
        var recovery = DesktopRecovery()
        for _ in 0..<50 {
            #expect(recovery.next(.scene) == .replan)
            #expect(recovery.next(.response) == .replan)
        }
        // Also with an input whose outcome is unknown: the model is told and looks for itself.
        recovery.beginInput()
        #expect(recovery.isUncertain)
        #expect(recovery.next(.scene) == .replan)
        recovery.acknowledge()
        #expect(!recovery.isUncertain)
        recovery.beginInput()
        recovery.resolve(.uncertain)
        #expect(recovery.next(.response) == .replan)
    }

    @Test internal func aLostConnectionIsRetriedAndProgressEarnsTheBudgetBack() {
        var recovery = DesktopRecovery()
        for _ in 0..<DesktopRecovery.reconnectLimit { #expect(recovery.next(.transport) == .replan) }
        #expect(recovery.next(.transport) == .pause)
        recovery.beginInput()
        recovery.resolve(.posted)
        #expect(recovery.next(.transport) == .replan)
    }

    @Test internal func aMissingPermissionEndsTheTask() {
        var recovery = DesktopRecovery()
        #expect(recovery.next(.blocked) == .pause)
    }
}
