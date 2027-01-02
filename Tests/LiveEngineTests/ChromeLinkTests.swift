import Foundation
import Testing
@testable import LiveEngine

@Suite struct PageSettleTests {
    /// Feeds the front tab as it was at each time and returns when the picture was due.
    private func due(_ samples: [(Double, String, Bool)]) -> Double? {
        var settle = PageSettle()
        return samples.first { settle.isDue(elapsed: $0.0, url: $0.1, loading: $0.2) }?.0
    }

    @Test func comesEarlyWhenNothingStarted() {
        let page = "https://example.com/"
        #expect(due(stride(from: 0.0, to: 2, by: 0.05).map { ($0, page, false) })! < 0.45)
    }

    @Test func waitsForALoadAndForItToDraw() {
        let samples: [(Double, String, Bool)] = stride(from: 0.0, to: 4, by: 0.05).map { t in
            (t, t < 0.1 ? "https://a.example/" : "https://b.example/", t >= 0.1 && t < 2.0)
        }
        let at = due(samples)!
        #expect(at >= 2.0 + PageSettle.drawn - 0.001 && at < 2.0 + PageSettle.drawn + 0.06)
    }

    @Test func anAddressChangeWithoutALoadStillWaitsToDraw() {
        let samples: [(Double, String, Bool)] = stride(from: 0.0, to: 2, by: 0.05).map { t in (t, t < 0.2 ? "https://a.example/" : "https://a.example/#b", false) }
        let at = due(samples)!
        #expect(at >= 0.2 + PageSettle.drawn - 0.001)
    }

    @Test func aPageThatNeverFinishesIsShownAfterTheLongestWait() {
        let samples: [(Double, String, Bool)] = stride(from: 0.0, to: 12, by: 0.5).map { ($0, "https://slow.example/", true) }
        #expect(due(samples) == PageSettle.longest)
    }
}

@Suite struct ChromeHostTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ovc-chrome-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func installsWhereNoHostIsAndKeepsAnotherAppsHost() throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let mine = root.appending(path: "mine"), theirs = root.appending(path: "theirs")
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        let other = Data(#"{"name":"com.signalratio.voicecursor.browser","path":"/elsewhere/native-host"}"#.utf8)
        try other.write(to: theirs.appending(path: "\(ChromeLink.hostName).json"))
        let socket = root.appending(path: "bridge/bridge.sock").path
        try ChromeLink.installHost(socketPath: socket, folders: [mine, theirs])

        let written = try Data(contentsOf: mine.appending(path: "\(ChromeLink.hostName).json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: written) as? [String: Any])
        #expect(manifest["path"] as? String == root.appending(path: "bridge/native-host").path)
        #expect((manifest["allowed_origins"] as? [String])?.count == ChromeLink.extensionIDs.count)
        #expect(try Data(contentsOf: theirs.appending(path: "\(ChromeLink.hostName).json")) == other)
        let script = try String(contentsOf: root.appending(path: "bridge/native-host"), encoding: .utf8)
        #expect(script.contains("exec /usr/bin/nc -U '\(socket)'"))
    }
}
