import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopTabSwitchTests {
    /// A pending click remembers a position. Only the fake input sink resolves it to a tab.
    private struct PendingClick {
        let ticket: DesktopSchedule.Ticket
        let index: Int
    }

    private struct FakeTabs {
        var ids: [Int]
        private(set) var selections: [Int]
        private var schedule = DesktopSchedule()
        private var policy = DesktopSessionPolicy()

        init(_ ids: [Int], selected: Int) {
            self.ids = ids
            selections = [selected]
        }

        mutating func plan(_ id: Int, task: UUID, frame: UInt64) throws -> PendingClick {
            let index = try #require(ids.firstIndex(of: id))
            return PendingClick(ticket: schedule.bind(task: task, frame: frame), index: index)
        }

        mutating func interrupt(_ input: DesktopSessionPolicy.Input) throws {
            let decision = policy.handle(input, at: .seconds(1))
            try #require(decision == .interrupt)
            // Stand in for the session forwarding the interruption to its input queue.
            schedule.invalidate()
        }

        mutating func deliver(_ click: PendingClick) {
            guard schedule.claim(click.ticket) else { return }
            defer { schedule.release(click.ticket) }
            selections.append(ids[click.index])
        }
    }

    @Test func uninterruptedClickSelectsTheRequestedTab() throws {
        var tabs = FakeTabs([1, 2, 3, 4, 5, 6], selected: 6)
        let click = try tabs.plan(4, task: UUID(), frame: 1)
        tabs.deliver(click)
        #expect(tabs.selections == [6, 4])
    }

    @Test func reorderedTabRequiresAFreshPosition() throws {
        var tabs = FakeTabs([1, 2, 3, 4, 5, 6], selected: 6)
        let task = UUID()
        let old = try tabs.plan(4, task: task, frame: 1)
        tabs.ids.swapAt(2, 3)
        try tabs.interrupt(.manual)
        #expect(tabs.ids[old.index] == 3)
        tabs.deliver(old)
        #expect(tabs.selections == [6])

        let fresh = try tabs.plan(4, task: task, frame: 2)
        tabs.deliver(old)
        tabs.deliver(fresh)
        #expect(tabs.selections == [6, 4])
    }

    @Test func closingTheTargetDoesNotSelectItsNeighbor() throws {
        var tabs = FakeTabs([1, 2, 3, 4, 5, 6], selected: 1)
        let old = try tabs.plan(3, task: UUID(), frame: 1)
        tabs.ids.remove(at: old.index)
        try tabs.interrupt(.manual)
        #expect(tabs.ids[old.index] == 4)
        tabs.deliver(old)
        #expect(tabs.selections == [1])

        let next = try tabs.plan(5, task: UUID(), frame: 2)
        tabs.deliver(old)
        #expect(tabs.ids == [1, 2, 4, 5, 6])
        #expect(tabs.selections == [1])
        tabs.deliver(next)
        #expect(tabs.selections == [1, 5])
    }

    @Test func escapeRejectsALateClickEvenAfterResume() throws {
        var tabs = FakeTabs([1, 2, 3, 4, 5], selected: 1)
        var task = DesktopTask()
        task.begin("Switch tabs")
        let goal = try #require(task.current)
        let old = try tabs.plan(5, task: goal.id, frame: 1)
        try tabs.interrupt(.escape)
        task.pause()
        #expect(task.canResume)
        tabs.deliver(old)
        #expect(tabs.selections == [1])

        task.resume()
        let resumed = try #require(task.current)
        #expect(resumed.id == goal.id)
        let fresh = try tabs.plan(5, task: resumed.id, frame: 2)
        tabs.deliver(old)
        #expect(tabs.selections == [1])
        tabs.deliver(fresh)
        #expect(tabs.selections == [1, 5])
    }
}
