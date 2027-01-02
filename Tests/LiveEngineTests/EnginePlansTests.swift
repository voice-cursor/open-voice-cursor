import Foundation
import Testing
import LiveExecution
@testable import LiveEngine

struct EnginePlansTests {
    private func step(_ line: String) throws -> DesktopStep {
        try JSONDecoder().decode(DesktopStep.self, from: Data(line.utf8))
    }

    @Test func aReplyIsOverAtACommandWhoseResultComesLaterOrThatEndsTheTask() throws {
        for line in [#"["observe"]"#, #"["done"]"#, #"["answer","It is 42."]"#, #"["unfinished","The page did not load."]"#] {
            #expect(EnginePlans.closes(try step(line)), "\(line)")
        }
        for line in [#"["click",10,20]"#, #"["write","Ada"]"#, #"["key","return"]"#, #"["sleep",500]"#] {
            #expect(!EnginePlans.closes(try step(line)), "\(line)")
        }
    }
}
