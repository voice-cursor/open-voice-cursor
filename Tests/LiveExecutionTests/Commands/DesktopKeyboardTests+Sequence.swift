import Foundation
import Testing
@testable import LiveExecution

extension DesktopKeyboardTests {
    @Test internal func onePlanPreservesOrderAndLiteralRepetitions() throws {
        let line = Data(#"["keys",["4","4","+","1","minus","5"]]"#.utf8)
        let sequence = try JSONDecoder().decode(DesktopStep.self, from: line)
        #expect(sequence == .keys(["4", "4", "shift+equal", "1", "minus", "5"]))
        #expect(sequence.name == "keys")
    }

    @Test internal func aSequenceTakesAnyRealKeyAndNothingElse() throws {
        let line = Data(#"["keys",["1","2","8","*","4","6","return"]]"#.utf8)
        let sequence = try JSONDecoder().decode(DesktopStep.self, from: line)
        #expect(sequence == .keys(["1", "2", "8", "shift+8", "4", "6", "return"]))
        #expect(DesktopKeyboard().sequence(["numpad1", "numpad_enter"]) == ["numpad1", "numpad_enter"])
        for value in ["", "hold"] {
            let plan = #"["keys",["4","\#(value)"]]"#
            #expect(throws: (any Error).self) { try JSONDecoder().decode(DesktopStep.self, from: Data(plan.utf8)) }
        }
        #expect(DesktopKeyboard().sequence([]) == nil)
        #expect(DesktopKeyboard().sequence(Array(repeating: "1", count: 65)) == nil)
    }
}
