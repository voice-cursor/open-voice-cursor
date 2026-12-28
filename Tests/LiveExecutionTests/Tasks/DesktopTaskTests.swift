import Testing
@testable import LiveExecution

internal struct DesktopTaskTests {
    @Test internal func idleInputCannotResumeAnOldTask() {
        var task = DesktopTask()
        task.pause()
        #expect(!task.canResume)
        task.begin("first")
        task.clear()
        task.pause()
        #expect(task.pausedGoal == nil)
    }

    @Test internal func onlyExplicitResumeRestoresTheGoal() {
        var task = DesktopTask()
        task.begin("first")
        #expect(!task.canResume)
        task.pause()
        task.pause()
        #expect(task.canResume)
        #expect(task.pausedGoal == "first")
        task.begin("replacement")
        #expect(!task.canResume)
        task.pause()
        #expect(task.pausedGoal == "replacement")
        task.clear()
        #expect(!task.canResume)
    }

    @Test internal func interruptedTasksAreNeverAutomaticallyResent() {
        var task = DesktopTask()
        task.begin("one")
        task.pause()
        task.begin("two")
        task.finish()
        #expect(task.pausedGoal == "one")
        task.resume()
        task.cancel()
        #expect(!task.canResume)
    }
}

extension DesktopTaskTests {
    @Test internal func identicalWordsDoNotResumeAnUnrelatedTask() throws {
        var tasks = DesktopTask()
        tasks.begin("same")
        let first = try #require(tasks.current)
        tasks.pause(receipts: ["posted"], uncertain: true)
        tasks.begin("same")
        let second = try #require(tasks.current)
        #expect(first.id != second.id)
        tasks.finish()
        let checkpoint = tasks.resume()
        let resumed = try #require(checkpoint)
        #expect(resumed.id == first.id)
        #expect(resumed.revision > first.revision)
        #expect(resumed.uncertain)
        #expect(resumed.receipts == ["posted"])
        let staleCompletion = tasks.finish(ifCurrent: first)
        #expect(!staleCompletion)
        let latestCompletion = tasks.finish(ifCurrent: resumed)
        #expect(latestCompletion)
    }

    @Test internal func cancellationDropsOnlyTheCurrentGoal() {
        var tasks = DesktopTask()
        tasks.begin("first")
        tasks.pause()
        tasks.begin("second")
        tasks.cancel()
        #expect(tasks.pausedGoal == "first")
        tasks.clear()
        let afterHangup = tasks.resume()
        #expect(afterHangup == nil)
    }

    @Test internal func suspendedTasksRemainResumableByID() throws {
        var tasks = DesktopTask()
        for index in 1...6 {
            tasks.begin(String(index))
            tasks.pause()
        }
        #expect(tasks.queued.map(\.instruction) == ["1", "2", "3", "4", "5", "6"])
        let chosen = try #require(tasks.queued.first)
        let selected = tasks.resume(id: chosen.id)
        #expect(selected?.instruction == "1")
        tasks.finish()
        #expect(tasks.pausedGoal == "6")
    }
}
