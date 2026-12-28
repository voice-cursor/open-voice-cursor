import CoreGraphics
import XCTest
import OpenVoiceCursorCore
@testable import LiveBrain

/// The capsule steps aside for the model's own pointer commands instead of having them refused.
@MainActor final class CapsuleAsideTests: XCTestCase {
    /// Moves its window in the fake window list a moment after it is asked, as a real panel does.
    private final class FakeCapsule: LiveCapsule {
        let desktop: FakeDesktop
        var windowID: Int? = 9
        var moves = 0
        var top = CGRect(x: 60, y: 0, width: 80, height: 30)
        var bottom = CGRect(x: 60, y: 90, width: 80, height: 30)
        var stuck = false
        init(_ desktop: FakeDesktop) {
            self.desktop = desktop
            desktop.windowList.insert(WindowStamp(id: 9, pid: getpid(), bounds: top, isOwn: true, layer: 25), at: 0)
        }
        func moveAside() {
            moves += 1
            guard !stuck else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 40_000_000)
                guard let index = desktop.windowList.firstIndex(where: { $0.id == 9 }) else { return }
                let now = desktop.windowList[index].bounds == top ? bottom : top
                desktop.windowList[index] = WindowStamp(id: 9, pid: getpid(), bounds: now, isOwn: true, layer: 25)
            }
        }
    }

    private var desktop: FakeDesktop!
    private var sink: RecordingSink!
    private var capsule: FakeCapsule!

    override func setUp() async throws {
        desktop = FakeDesktop()
        sink = RecordingSink()
        capsule = FakeCapsule(desktop)
        desktop.capsule = capsule
    }

    private func perform(_ line: String) async throws -> Outcome {
        let gate = LiveGate()
        let executor = Executor(sink: sink, gate: gate, desktop: desktop, frames: FakeFrames(makeFrame(id: 1)))
        // The turn started with the capsule at the top, where the picture leaves it out.
        let context = StepContext(run: gate.ticket, turn: 1, frame: makeFrame(id: 1), windows: desktop.windowList,
                                  front: desktop.front?.pid, focus: desktop.focused.element)
        return await executor.perform(try Step(line: line), context)
    }

    private func reason(_ outcome: Outcome) -> Rejection? {
        if case .refused(_, _, let reason, _) = outcome { return reason }
        return nil
    }

    /// The model never sees the capsule, so a click there always means what lies below it, even on the capsule's own buttons.
    func testClickUnderTheCapsuleMovesItThenRuns() async throws {
        let outcome = try await perform("click 100 10")
        XCTAssertTrue(outcome.ran, "\(outcome)")
        XCTAssertEqual(capsule.moves, 1)
        XCTAssertEqual(sink.actions, [.click(CGPoint(x: 100, y: 10), count: 1)])
    }

    func testDragAndScrollUnderTheCapsuleMoveIt() async throws {
        let drag = try await perform("drag 100 10 100 60")
        XCTAssertTrue(drag.ran, "\(drag)")
        XCTAssertEqual(capsule.moves, 1)
        // Now at the bottom, and in the way again.
        let scroll = try await perform("scroll 100 100 down 3")
        XCTAssertTrue(scroll.ran, "\(scroll)")
        XCTAssertEqual(capsule.moves, 2)
    }

    func testClickElsewhereLeavesItWhereItIs() async throws {
        let outcome = try await perform("click 100 60")
        XCTAssertTrue(outcome.ran)
        XCTAssertEqual(capsule.moves, 0)
    }

    func testCapsuleThatCannotMoveStillRefuses() async throws {
        capsule.stuck = true
        let stuck = try await perform("click 100 10")
        XCTAssertEqual(reason(stuck), .ownWindow)
        // While the user types a task into it, it does not offer to move at all.
        (capsule.stuck, capsule.windowID) = (false, nil)
        let typing = try await perform("click 100 10")
        XCTAssertEqual(reason(typing), .ownWindow)
        XCTAssertEqual(capsule.moves, 1)
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testOtherOwnWindowsStillRefuse() async throws {
        desktop.windowList.insert(WindowStamp(id: 10, pid: getpid(), bounds: CGRect(x: 80, y: 50, width: 40, height: 20),
                                              isOwn: true, layer: 25), at: 0)
        let outcome = try await perform("click 100 60")
        XCTAssertEqual(reason(outcome), .ownWindow)
        XCTAssertEqual(capsule.moves, 0)
        XCTAssertTrue(sink.actions.isEmpty)
    }

    func testKeysNeverMoveIt() async throws {
        desktop.ownsKeyboard = true
        let outcome = try await perform("type hello")
        XCTAssertEqual(reason(outcome), .ownWindow)
        XCTAssertEqual(capsule.moves, 0)
    }
}
