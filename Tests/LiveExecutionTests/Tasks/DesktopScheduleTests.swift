import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopScheduleTests {
    @Test internal func newScreenInvalidatesOnlyTheUnstartedPlan() throws {
        var lane = DesktopSchedule()
        let task = UUID()
        let first = lane.bind(task: task, frame: 10)
        let older = lane.replaceIfNewer(9)
        #expect(!older)
        let same = lane.replaceIfNewer(10)
        #expect(!same)
        let newer = lane.replaceIfNewer(11)
        #expect(newer)
        let staleClaim = lane.claim(first)
        #expect(!staleClaim)
        let fresh = lane.bind(task: task, frame: 11)
        let freshClaim = lane.claim(fresh)
        #expect(freshClaim)
        let replacedDuringInput = lane.replaceIfNewer(12)
        #expect(!replacedDuringInput)
        let overlappingClaim = lane.claim(fresh)
        #expect(!overlappingClaim)
        lane.release(fresh)
        let replacedAfterInput = lane.replaceIfNewer(12)
        #expect(replacedAfterInput)
    }

    @Test internal func cancellationKeepsThePhysicalLaneUntilReturn() {
        var lane = DesktopSchedule()
        let active = lane.bind(task: UUID(), frame: nil)
        let initialClaim = lane.claim(active)
        #expect(initialClaim)
        lane.invalidate()
        let next = lane.bind(task: UUID(), frame: 4)
        let overlappingClaim = lane.claim(next)
        #expect(!overlappingClaim)
        lane.release(active)
        let expiredClaim = lane.claim(active)
        #expect(!expiredClaim)
        let nextClaim = lane.claim(next)
        #expect(nextClaim)
        lane.release(active)
        let duplicateClaim = lane.claim(next)
        #expect(!duplicateClaim)
    }

    @Test internal func theUsersOwnInputAfterTheLookStopsTheReply() {
        var lane = DesktopSchedule()
        let task = UUID()
        // Nothing the user did yet: any reply may go out.
        let first = lane.bind(task: task, frame: 10, seen: 20)
        #expect(lane.isCurrent(first))
        // The user clicked after the picture was read, while the request was on its way.
        lane.userActed(at: 25)
        #expect(!lane.isCurrent(first))
        // A late report of an earlier input does not undo a later one.
        lane.userActed(at: 22)
        #expect(lane.userInput == 25)
        // The screen did not change: the frame is as old as before, but the look is new.
        let next = lane.bind(task: task, frame: 10, seen: 30)
        #expect(lane.isCurrent(next))
        // A reply with no picture is left alone.
        let blind = lane.bind(task: task, frame: nil)
        #expect(lane.isCurrent(blind))
    }
}
