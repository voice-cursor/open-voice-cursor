import Foundation
import Testing
@testable import LiveExecution

internal struct ResponseBranchTests {
    @Test internal func supersededStreamsNeverReachCommandParsing() throws {
        let created = #"{"type":"response.created","response":{"id":"first"}}"#
        let old = ResponseBranch()
        let current = ResponseBranch()
        let item = try old.wrap(#"{"type":"response.output_item.done","item":{"type":"message"}}"#)
        #expect(try old.accepts(item))
        #expect(try !current.accepts(item))
        #expect(throws: (any Error).self) { try current.accepts(created) }
        #expect(throws: (any Error).self) { try current.wrap(item) }
    }
}
