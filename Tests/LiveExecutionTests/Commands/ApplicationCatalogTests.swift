import Foundation
import Testing
@testable import LiveExecution

internal struct ApplicationCatalogTests {
    @Test internal func resolvesMetadataWithoutInterpretingSpeech() {
        let catalog = ApplicationCatalog(names: [
            "org.river.Lantern": ["Lantern", "灯笼", "Editor"], "org.sun.Writer": ["Editor", "Writer"]
        ])
        #expect(catalog.identifier(for: "灯笼") == "org.river.Lantern")
        #expect(catalog.identifier(for: "org.RIVER.lantern") == "org.river.Lantern")
        #expect(catalog.identifier(for: "River Lantern") == "org.river.Lantern")
        #expect(catalog.identifier(for: "  WRITER  ") == "org.sun.Writer")
        #expect(catalog.identifier(for: "Editor") == nil)
        #expect(catalog.identifier(for: "Open Lantern") == nil)
        #expect(catalog.identifier(for: "打开灯笼") == nil)
        #expect(catalog.identifier(for: "/Applications/Lantern.app") == nil)
        #expect(catalog.identifier(for: "lantern://") == nil)
        #expect(catalog.identifier(for: " ") == nil)
    }

    @Test internal func steeringKeepsItsOriginalAddress() throws {
        let update = #"{"type":"response.steer","previous_response_id":"old","input":[]}"#
        #expect(try ResponseBranch().wrap(update) == update)
    }
}
