import Testing
@testable import LiveExecution

internal struct DesktopConversationTests {
    @Test internal func orderedFinalsWaitForTheCorrection() {
        var conversation = DesktopConversation()
        conversation.hold("Open the map")
        conversation.hold("Find Paris")
        #expect(conversation.preview("Actually Lyon") == "Open the map\nFind Paris\nActually Lyon")
        #expect(conversation.finish("Lyon instead") == .submit("Open the map\nFind Paris\nLyon instead"))
        #expect(conversation.finish("Next") == .submit("Next"))
    }

    @Test internal func lostCorrectionNeverReleasesTheOriginalCommand() {
        var conversation = DesktopConversation()
        conversation.hold("Open the map")
        #expect(conversation.finish(nil) == .incomplete)
        #expect(conversation.finish(nil) == .idle)
        #expect(conversation.finish("   ") == .idle)
        #expect(conversation.finish("New") == .submit("New"))
    }

    @Test internal func takeoverDropsUndispatchedWords() {
        var conversation = DesktopConversation()
        conversation.hold("Old")
        conversation.clear()
        #expect(conversation.preview("New") == "New")
        #expect(conversation.finish("New") == .submit("New"))
    }

    @Test internal func overflowAndMissingSegmentsFailClosed() {
        var conversation = DesktopConversation()
        conversation.hold(nil)
        #expect(conversation.preview("missing") == "")
        #expect(conversation.finish("Second") == .incomplete)
        for _ in 0..<12 { conversation.hold("more") }
        #expect(conversation.finish("Last") == .incomplete)
        #expect(conversation.finish("New") == .submit("New"))
    }

    @Test internal func speechBoundaryNeverTurnsAnOlderFragmentIntoAnAction() {
        var conversation = DesktopConversation()
        conversation.hold("First part")
        #expect(conversation.preview("  ") == "")
        #expect(conversation.context == "First part")
        #expect(conversation.preview("Revised") == "First part\nRevised")
        #expect(conversation.finish("Correction") == .submit("First part\nCorrection"))
        #expect(conversation.context == nil)
    }

    @Test internal func incompleteBurstCannotSupplyContextOrJoinALaterRequest() {
        var conversation = DesktopConversation()
        conversation.hold("Past")
        conversation.hold(nil)
        #expect(conversation.context == nil)
        #expect(conversation.preview("Next") == "")
        #expect(conversation.finish("Next") == .incomplete)
        #expect(conversation.preview("Fresh") == "Fresh")
    }
}
