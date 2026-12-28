import CoreGraphics
import Providers
import XCTest
import OpenVoiceCursorCore
@testable import LiveBrain

final class QuickGuardTests: XCTestCase {
    let window = WindowStamp(id: 1, pid: 42, bounds: CGRect(x: 0, y: 0, width: 200, height: 120), isOwn: false)

    func testSameFrameIsClear() {
        let frame = makeFrame(id: 1)
        XCTAssertEqual(QuickGuard().check(seen: frame, latest: frame, pixel: CGPoint(x: 100, y: 60),
                                          windowThen: window, windowNow: window), .clear(changed: 0))
    }

    func testChangedPatchIsStale() {
        let seen = makeFrame(id: 1)
        let now = makeFrame(id: 2, mark: CGRect(x: 80, y: 50, width: 40, height: 20))
        guard case .stale(let changed) = QuickGuard().check(seen: seen, latest: now, pixel: CGPoint(x: 100, y: 60),
                                                            windowThen: window, windowNow: window) else {
            return XCTFail("A popup over the target must be stale")
        }
        XCTAssertGreaterThan(changed, QuickGuard.maxChangedFraction)
    }

    func testChangeOutsidePatchIsIgnored() {
        let seen = makeFrame(id: 1)
        let now = makeFrame(id: 2, mark: CGRect(x: 0, y: 0, width: 50, height: 30))
        XCTAssertEqual(QuickGuard().check(seen: seen, latest: now, pixel: CGPoint(x: 150, y: 90),
                                          windowThen: window, windowNow: window), .clear(changed: 0))
    }

    func testSmallChangeBelowEightPercentIsClear() {
        let seen = makeFrame(id: 1)
        // 4 x 4 = 16 of 2304 pixels, under one percent.
        let now = makeFrame(id: 2, mark: CGRect(x: 98, y: 58, width: 4, height: 4))
        guard case .clear(let changed) = QuickGuard().check(seen: seen, latest: now, pixel: CGPoint(x: 100, y: 60),
                                                            windowThen: window, windowNow: window) else {
            return XCTFail("A caret-sized change must not block")
        }
        XCTAssertLessThan(changed, 0.01)
    }

    func testSmallBrightnessShiftIsNotAChange() {
        let seen = makeFrame(id: 1, fill: 100)
        let now = makeFrame(id: 2, fill: 115)
        XCTAssertEqual(QuickGuard.changedFraction(seen, now, at: CGPoint(x: 100, y: 60)), 0)
    }

    func testOtherWindowAtPointIsRefused() {
        let frame = makeFrame(id: 1)
        let other = WindowStamp(id: 9, pid: 77, bounds: CGRect(x: 60, y: 40, width: 80, height: 40), isOwn: false)
        XCTAssertEqual(QuickGuard().check(seen: frame, latest: frame, pixel: CGPoint(x: 100, y: 60),
                                          windowThen: window, windowNow: other), .windowChanged)
        let moved = WindowStamp(id: 1, pid: 42, bounds: CGRect(x: 10, y: 0, width: 200, height: 120), isOwn: false)
        XCTAssertEqual(QuickGuard().check(seen: frame, latest: frame, pixel: CGPoint(x: 100, y: 60),
                                          windowThen: window, windowNow: moved), .windowChanged)
    }

    func testOwnWindowIsRefused() {
        let frame = makeFrame(id: 1)
        let own = WindowStamp(id: 5, pid: getpid(), bounds: CGRect(x: 0, y: 0, width: 200, height: 120), isOwn: true)
        XCTAssertEqual(QuickGuard().check(seen: frame, latest: frame, pixel: CGPoint(x: 100, y: 60),
                                          windowThen: window, windowNow: own), .ownWindow)
    }

    func testPatchClipsAtImageEdges() {
        let seen = makeFrame(id: 1)
        let now = makeFrame(id: 2, mark: CGRect(x: 0, y: 0, width: 36, height: 16))
        XCTAssertEqual(QuickGuard.changedFraction(seen, now, at: CGPoint(x: 0, y: 0)), 1)
    }

    func testTopmostLayerZeroWindowWins() {
        let front = WindowStamp(id: 2, pid: 7, bounds: CGRect(x: 50, y: 50, width: 20, height: 20), isOwn: false)
        XCTAssertEqual(WindowList.top(at: CGPoint(x: 55, y: 55), in: [front, window]), front)
        XCTAssertEqual(WindowList.top(at: CGPoint(x: 5, y: 5), in: [front, window]), window)
        let parsed = WindowList.parse([
            ["kCGWindowLayer": 25, "kCGWindowNumber": 3, "kCGWindowOwnerPID": Int32(1),
             "kCGWindowBounds": ["X": 0, "Y": 0, "Width": 10, "Height": 10]],
            ["kCGWindowLayer": 0, "kCGWindowNumber": 4, "kCGWindowOwnerPID": Int32(2),
             "kCGWindowBounds": ["X": 1, "Y": 2, "Width": 30, "Height": 40]],
        ], ownPID: 2)
        XCTAssertEqual(parsed, [WindowStamp(id: 4, pid: 2, bounds: CGRect(x: 1, y: 2, width: 30, height: 40), isOwn: true)])
    }

    func testCheckCostsWellUnderFiveMilliseconds() {
        let seen = makeFrame(id: 1)
        let now = makeFrame(id: 2, mark: CGRect(x: 80, y: 50, width: 40, height: 20))
        let start = nowMs()
        for _ in 0..<200 {
            _ = QuickGuard().check(seen: seen, latest: now, pixel: CGPoint(x: 100, y: 60), windowThen: window, windowNow: window)
        }
        XCTAssertLessThan((nowMs() - start) / 200, 5)
    }
}

final class CommandTests: XCTestCase {
    func testParsesCompactLines() throws {
        XCTAssertEqual(try Step(line: "click 640 400 double").command, .click(x: 640, y: 400, .double))
        XCTAssertEqual(try Step(line: "type hello\\nworld").command, .type("hello\nworld"))
        XCTAssertEqual(try Step(line: "key Cmd+Shift+Z").command, .key(KeyChord("cmd+shift+z")!))
        XCTAssertEqual(try Step(line: "key alt+left").command, .key(KeyChord("opt+left")!))
        XCTAssertEqual(try Step(line: "scroll 10 20 down 99").command, .scroll(x: 10, y: 20, .down, amount: 30))
        XCTAssertThrowsError(try Step(line: "confirm click 1 2"), "there is no such mark any more")
        XCTAssertEqual(try Step(line: "cancel_current_task").command, .cancelCurrentTask)
        XCTAssertEqual(try Step(line: "ask_user ¿Cuál de las dos?").command, .askUser("¿Cuál de las dos?"))
        XCTAssertEqual(try Step(line: "finish unverified the mail may be queued").command, .finish(.unverified, "the mail may be queued"))
        XCTAssertEqual(try Step(line: "finish stuck").command, .finish(.stuck, ""))
        XCTAssertEqual(try Step(line: "inspect").command, .inspect(nil))
        XCTAssertEqual(try Step(line: "inspect 10, 20, 300, 40").command, .inspect(CGRect(x: 10, y: 20, width: 300, height: 40)))
        XCTAssertThrowsError(try Step(line: "inspect 10 20"))
        XCTAssertEqual(try Step(line: "hold 1 2").command, .hold(x: 1, y: 2))
        XCTAssertEqual(try Step(line: "list_apps").command, .listApps)
        XCTAssertEqual(try Step(line: "done Exported the PDF").command, .done)
    }

    func testHarmlessFormattingIsAcceptedAndTypedTextIsKept() throws {
        for line in ["- click 640 400", "1. click 640 400", "`click 640 400`", "click (640, 400)", "click 640, 400."] {
            XCTAssertEqual(try Step(line: line).command, .click(x: 640, y: 400, .left), line)
        }
        XCTAssertEqual(try Step(line: "type Total (1, 2). ").command, .type("Total (1, 2). "))
    }

    func testTypedTextStaysAsTheUserSaidItInAnyLanguage() throws {
        for text in ["¿Qué pasó, señor Núñez?", "你好，世界。", "請幫我寫信。", "Olá 👋 naïve", "取消", "stop"] {
            XCTAssertEqual(try Step(line: "type " + text).command, .type(text))
            XCTAssertEqual(Executor.pieces(of: text).joined(), text)
        }
        XCTAssertEqual(try Step(line: "open_app 备忘录").command, .openApp("备忘录"))
    }

    func testKeyLinesNameTheNewKeysByCharacterOrName() throws {
        let cases = ["key cmd+,": "cmd+comma", "key cmd + comma": "cmd+comma", "key cmd++": "cmd+plus", "key cmd+.": "cmd+period",
                     "key cmd+shift+.": "cmd+shift+period", "key ;": "semicolon", "key ctrl+backtick": "ctrl+grave",
                     "key F5.": "f5", "key forward_delete": "forwarddelete", "key numpad1": "numpad1", "key return.": "return"]
        for (line, chord) in cases {
            XCTAssertEqual(try Step(line: line).command, .key(try XCTUnwrap(KeyChord(chord))), line)
        }
        XCTAssertThrowsError(try Step(line: "key cmd+")) { XCTAssertEqual(($0 as? CommandError)?.code, "unsupported_key") }
    }

    func testNewKeysStayOnTheStrictSideOfTheFocusChecks() throws {
        func chord(_ text: String) throws -> KeyChord { try XCTUnwrap(KeyChord(text)) }
        for text in ["f5", "f2", "numpadenter", "cmd+comma", "cmd+forwarddelete"] {
            XCTAssertFalse(LiveKeys.keepsFocus(try chord(text)), text)
        }
        for text in ["comma", "f5", "numpad1", "forwarddelete", "cmd+forwarddelete", "cmd+numpadenter", "shift+f11"] {
            XCTAssertTrue(LiveKeys.edits(.key(try chord(text))), text)
        }
    }

    func testRejectsBadLines() {
        XCTAssertThrowsError(try Step(line: "jump 1 2"))
        XCTAssertThrowsError(try Step(line: "click 1 2 3 4"))
        XCTAssertThrowsError(try Step(line: "key cmd+f13"))
        XCTAssertThrowsError(try Step(line: "key numpad10"))
        XCTAssertThrowsError(try Step(line: "click one two"))
    }

    func testAssemblerRunsEachLineWhenItsNewlineArrives() {
        var assembler = LiveLineAssembler()
        XCTAssertEqual(assembler.push("click 1 "), [])
        XCTAssertEqual(assembler.push("2\ntype a"), ["click 1 2"])
        XCTAssertEqual(assembler.flush(), ["type a"])
        XCTAssertEqual(assembler.push("```\n"), [])
    }

    func testTypingPiecesFitInputEvents() {
        let pieces = Executor.pieces(of: "abcdefghijk\nxy\tz")
        XCTAssertEqual(pieces, ["abcdefgh", "ijk", "\n", "xy", "\t", "z"])
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 8 && $0.utf16.count <= 20 })
    }

    func testPromptKeepsTheLivePacing() {
        XCTAssertTrue(LivePrompt.instructions.contains("At most 6 lines"))
        XCTAssertTrue(LivePrompt.instructions.contains("Each line runs as soon as it is complete"))
        XCTAssertFalse(LivePrompt.instructions.contains("confirm"), "no command waits for approval")
        XCTAssertEqual(LivePrompt.instructions.components(separatedBy: "cancel_current_task").count, 2, "declared once")
        XCTAssertFalse(LivePrompt.instructions.contains("\\\\"), "a line break in type is one backslash and n")
    }
}

final class RequestShapeTests: XCTestCase {
    func testRequestUsesFastTierLowEffortHighDetailAndNoStorage() throws {
        let frame = makeFrame(id: 1)
        let history: [[String: Any]] = [["role": "user", "content": "Instruction: open the File menu"]]
        let body = LiveAPI.body(options: LiveOptions(), history: history, words: nil, frame: frame)
        XCTAssertEqual(body["service_tier"] as? String, "fast")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "low")
        XCTAssertEqual(body["model"] as? String, "gpt-6.1-terra")
        let input = try XCTUnwrap(body["input"] as? [[String: Any]])
        XCTAssertEqual(input.count, 2)
        let screen = try XCTUnwrap(input.last?["content"] as? [[String: Any]])
        XCTAssertEqual(screen.last?["detail"] as? String, "high")
        XCTAssertEqual(screen.last?["type"] as? String, "input_image")

        let request = try LiveAPI.request(options: LiveOptions(), key: "k", body: body)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
    }

    func testTasksUseTheChosenSpeed() throws {
        func body(_ speed: ReasoningEffort) throws -> [String: Any] {
            let options = LiveOptions(config: ProviderConfig(model: "gpt-6.1-terra", apiKey: "k", effort: speed))
            return LiveAPI.body(options: options, history: [], words: nil, frame: makeFrame(id: 1))
        }
        func effort(_ body: [String: Any]) -> String? { (body["reasoning"] as? [String: String])?["effort"] }
        var quick = try body(.noReasoning), standard = try body(.standard)
        XCTAssertEqual(effort(quick), "none")
        XCTAssertEqual(effort(standard), "low")
        quick["reasoning"] = nil
        standard["reasoning"] = nil
        XCTAssertEqual(quick as NSDictionary, standard as NSDictionary, "picture, tier and instructions are the same")
    }

    func testATaskSendsTheChosenEffortAndTheWarmUpStaysLow() throws {
        let options = LiveOptions(config: ProviderConfig(model: "gpt-6.2-sol", apiKey: "k", effort: .max))
        XCTAssertEqual(options.model, "gpt-6.2-sol")
        let body = LiveAPI.body(options: options, history: [], words: nil, frame: makeFrame(id: 1))
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "max")
        let data = try XCTUnwrap(LiveBrain.primeRequest(options: options, key: "k").httpBody)
        let prime = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((prime["reasoning"] as? [String: String])?["effort"], "low")
    }

    func testWarmUpIsTheSameAtEitherSpeed() throws {
        let options = LiveOptions(config: ProviderConfig(model: "gpt-6.1-terra", effort: .noReasoning))
        XCTAssertEqual(options.effort, "none")
        let data = try XCTUnwrap(LiveBrain.primeRequest(options: options, key: "k").httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "low")
    }

    func testPrimeUsesOnlyTheSyntheticImage() {
        let frame = SyntheticScreen.frame()
        XCTAssertFalse(frame.jpeg.isEmpty)
        XCTAssertEqual(frame.geometry.pixels, SyntheticScreen.size)
        XCTAssertTrue(frame.pixels.isEmpty, "The synthetic frame carries no screen pixels")
    }
}
