import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopStreamsTests {
    @Test internal func routesInterleavedEventsAndIsolatesInvalidOutput() throws {
        var streams = DesktopStreams()
        let vision = try streams.acquire(for: ResponseBranch())
        let action = try streams.acquire(for: ResponseBranch())
        #expect(vision != action)
        let event = try action.wrap(#"{"type":"response.created"}"#)
        #expect(try ResponseBranch.source(of: event) == action)
        #expect(try !vision.accepts(event))
        #expect(throws: CocoaError.self) { try ResponseBranch.source(of: "{}") }
        streams.retire(vision)
        streams.complete(action)
        let next = try streams.acquire(for: ResponseBranch())
        #expect(next != vision)
        #expect(try !next.accepts(vision.wrap("{}")))
    }

    @Test internal func predictionsLeaveRoomForActionsAndReviews() throws {
        var pool = DesktopStreams()
        for _ in 0..<3 { _ = try pool.acquire(for: ResponseBranch(), purpose: .prediction) }
        #expect(throws: DesktopStreams.Failure.self) {
            try pool.acquire(for: ResponseBranch(), purpose: .prediction)
        }
        let owner = ResponseBranch()
        let wire = try pool.acquire(for: owner)
        let review = try pool.acquire(for: ResponseBranch())
        #expect(wire != review)
        pool.complete(wire)
        #expect(try pool.acquire(for: owner) == wire)
    }

    @Test internal func sideRequestDoesNotOverwriteTheJustCompletedTurn() throws {
        var pool = DesktopStreams()
        let action = ResponseBranch()
        let first = try pool.acquire(for: action)
        pool.complete(first)
        let review = try pool.acquire(for: ResponseBranch())
        #expect(review != first)
        pool.complete(review)
        #expect(try pool.acquire(for: action) == first)
    }

    @Test internal func boundedReuseAcrossLongSession() throws {
        var streams = DesktopStreams()
        var names = Set<ResponseBranch>()
        let held = try streams.acquire(for: ResponseBranch())
        for _ in 0..<150 {
            let owner = ResponseBranch()
            let current = try streams.acquire(for: owner)
            #expect(current != held)
            names.insert(current)
            streams.complete(current)
            let continuation = try streams.acquire(for: owner)
            #expect(continuation == current)
            streams.complete(continuation)
        }
        #expect(names.count <= 8)
    }

    @Test internal func activeStreamsCannotBeReassigned() throws {
        var streams = DesktopStreams()
        let owner = ResponseBranch()
        let first = try streams.acquire(for: owner)
        #expect(throws: DesktopStreams.Failure.self) { try streams.acquire(for: owner) }
        for _ in 1..<DesktopStreams.capacity { _ = try streams.acquire(for: ResponseBranch()) }
        #expect(throws: DesktopStreams.Failure.self) { try streams.acquire(for: ResponseBranch()) }
        streams.complete(first)
        #expect(try streams.acquire(for: ResponseBranch()) == first)
    }
}
