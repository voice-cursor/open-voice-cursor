import Testing
@testable import LiveExecution

extension DesktopRecoveryTests {
    @Test internal func deliveredGestureDoesNotRequireAPixelChangeToEnd() {
        var recovery = DesktopRecovery()
        recovery.beginInput()
        recovery.resolve(.posted)
        #expect(recovery.completion == .delivered)
        #expect(recovery.next(.response) == .replan)
    }

    @Test internal func anUncertainDispatchIsReportedAndDoesNotEndTheTask() {
        var recovery = DesktopRecovery()
        recovery.beginInput()
        #expect(recovery.completion == .uncertain)
        recovery.resolve(.uncertain)
        #expect(recovery.completion == .uncertain)
        #expect(recovery.next(.transport) == .replan)
    }

    @Test internal func aSpeechRevisionCanFinishTheSameNativeActivationOnce() {
        var recovery = DesktopRecovery()
        recovery.beginInput()
        recovery.resolve(.posted, action: .open("app"))
        #expect(recovery.awaitingActivation)
        recovery.beginInput()
        recovery.resolve(.uncertain, action: .open("app"))
        #expect(!recovery.awaitingActivation)
        #expect(recovery.completion == .uncertain)
    }

    @Test internal func anAppSwitchCannotClearAnEarlierUnobservedInput() {
        var recovery = DesktopRecovery()
        recovery.beginInput()
        recovery.resolve(.posted, action: .key("a"))
        recovery.beginInput()
        recovery.resolve(.posted, action: .open("app"))
        #expect(!recovery.awaitingActivation)
        #expect(recovery.next(.response) == .replan)
    }
}
