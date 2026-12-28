import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
import Providers
import OpenVoiceCursorCore
@testable import LiveBrain

/// The real model summarizes a synthetic article longer than the screen. The article is drawn here, never captured;
/// its scroll and keys move a fake viewport, so nothing reaches the Mac.
/// Runs only with OVC_LIVE_SMOKE=1 and OPENAI_API_KEY set. OVC_LIVE_MODEL picks another model,
/// OVC_LIVE_EFFORT sets the reasoning effort, OVC_LIVE_HTTP=1 sends every request over HTTPS instead of the WebSocket; OVC_LIVE_VERBOSE=1 also prints each reply line.
@MainActor final class LiveSummaryTests: XCTestCase {
    static let sections: [(title: String, body: String, fact: [String])] = [
        ("How it began", "The Harbor Lantern Festival was founded in 1987 by Ada Morrow, a fisherman's daughter who hung the first "
            + "lanterns along the old breakwater after a winter storm. Only a few neighbours came that first night, but the idea "
            + "of lighting the harbour for the boats still at sea caught on quickly.", ["1987"]),
        ("What the lanterns are made of", "Every lantern is sewn from recycled sailcloth donated by the boatyards. This year volunteers "
            + "stitched 2,400 lanterns over six weekends in the church hall, each one stamped with the name of a boat. Old sails that "
            + "are too worn to stitch are cut into bunting for the market stalls.", ["2,400", "2400", "sailcloth"]),
        ("A record crowd", "Last year the festival drew a record 41,000 visitors over two nights, almost ten times the population of "
            + "Port Ellery. All of the money raised went to the volunteer lifeboat station, which used it to replace its oldest "
            + "inshore boat.", ["41,000", "41000", "41 000", "41k"]),
        ("The fireworks argument", "Not everyone was happy. After complaints from farmers about frightened livestock, the town council "
            + "voted 5 to 4 to replace the fireworks with a silent lantern release over the water. Some residents still argue the "
            + "festival lost its loudest tradition.", ["5 to 4", "5-4", "5–4", "silent"]),
        ("Food on the quay", "The longest queue is always at the smoked mackerel stall run by the Pryce family, who smoke the fish over "
            + "oak chips in a converted rowing boat. Other stalls sell crab rolls, seaweed crisps and hot cider.", ["mackerel"]),
        ("What changes next year", "Because of the harbour wall repairs, next year's festival moves to October 12 and to a new site at "
            + "Gull Point, a mile north of the town. Organisers will run free buses from the station every twenty minutes.",
         ["October 12", "Oct 12", "12 October", "Gull Point"]),
    ]

    func testSummarizesAnArticleLongerThanTheScreen() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["OVC_LIVE_SMOKE"] == "1", let key = environment["OPENAI_API_KEY"], !key.isEmpty else {
            throw XCTSkip("Set OVC_LIVE_SMOKE=1 and OPENAI_API_KEY to run")
        }
        let article = Article(sections: Self.sections)
        let frames = FakeFrames(article.frame(id: 1))
        let sink = ArticleSink(article: article, frames: frames)
        let desktop = FakeDesktop()
        desktop.displayRect = CGRect(origin: .zero, size: Article.viewport)
        desktop.windowList = [WindowStamp(id: 1, pid: 42, bounds: desktop.displayRect, isOwn: false)]
        desktop.front = (42, "com.example.reader")
        desktop.bundles = [42: "com.example.reader"]
        let events = Collector()
        var options = LiveOptions(model: environment["OVC_LIVE_MODEL"])
        // `none` is the lowest reasoning effort, which GPT-6.1 Terra takes.
        if let effort = environment["OVC_LIVE_EFFORT"], !effort.isEmpty { options.effort = effort }
        let http = environment["OVC_LIVE_HTTP"] == "1" || environment["OVC_LIVE_VERBOSE"] == "1"
        let socket: @Sendable () throws -> any ResponsesChannel = { try ResponsesSocket(apiKey: key) }
        // Over HTTPS each reply line can be shown; the article is synthetic, so there is nothing private in it.
        let verbose = environment["OVC_LIVE_VERBOSE"] == "1"
        let reader: LiveReader = { request, log, first, onLine in
            try await LiveAPI.read(request, log: log, onFirst: first) { line in
                if verbose { print("LIVE_SUMMARY line: \(line)") }
                onLine(line)
            }
        }
        let brain = LiveBrain(options: options, key: key, frames: frames, desktop: desktop, sink: sink, log: nil,
                              onEvent: { events.add($0) }, reader: reader, connect: http || verbose ? nil : socket)
        brain.start()
        let started = nowMs()
        brain.submit("Summarize this article for me.")
        let ended = await waitUntil(300) {
            events.kinds().contains { [.answered, .failed, .asked, .finished, .finishedWithoutAction, .finishedUnverified, .stopped].contains($0) }
        }
        brain.shutdown()
        let end = events.events.last { [.answered, .failed, .asked, .finished, .finishedWithoutAction, .finishedUnverified, .stopped].contains($0.kind) }
        let requests = events.kinds().filter { $0 == .request }.count
        let answer = end?.kind == .answered ? end?.note ?? "" : ""
        let found = Self.sections.map { section in section.fact.contains { answer.localizedCaseInsensitiveContains($0) } }
        print("LIVE_SUMMARY model=\(options.model) effort=\(options.effort) transport=\(http ? "http" : "ws") end=\(end?.kind.rawValue ?? "none") "
              + "reason=\(end?.reason?.rawValue ?? "-") requests=\(requests) seconds=\(Int((nowMs() - started) / 1000)) "
              + "reached=\(sink.furthest)/\(article.maxOffset) facts=\(found.map { $0 ? "1" : "0" }.joined()) "
              + "point=\(end?.point.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none")")
        print("LIVE_SUMMARY answer: " + (end?.note ?? "").replacingOccurrences(of: "\n", with: " / "))
        XCTAssertTrue(ended)
        XCTAssertEqual(end?.kind, .answered)
        XCTAssertTrue(found.first == true, "The summary keeps the start of the article")
        XCTAssertTrue(found.last == true, "The summary reaches the end of the article")
        XCTAssertGreaterThanOrEqual(found.filter { $0 }.count, 5)
    }
}

/// A long page drawn once, shown one screen at a time.
final class Article: @unchecked Sendable {
    static let viewport = CGSize(width: 1280, height: 800)
    private let page: CGImage
    var maxOffset: Int { max(0, page.height - Int(Self.viewport.height)) }

    init(sections: [(title: String, body: String, fact: [String])]) {
        let text = NSMutableAttributedString()
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        paragraph.paragraphSpacing = 18
        func add(_ string: String, _ font: NSFont) {
            text.append(NSAttributedString(string: string + "\n", attributes: [.font: font, .foregroundColor: NSColor.black,
                                                                               .paragraphStyle: paragraph]))
        }
        add("The Port Ellery Gazette", .boldSystemFont(ofSize: 20))
        add("The Harbor Lantern Festival: thirty-seven years of light", .boldSystemFont(ofSize: 36))
        add("A long read about the town's favourite night, its history, its arguments and its future.", .systemFont(ofSize: 22))
        for section in sections {
            add(section.title, .boldSystemFont(ofSize: 28))
            add(section.body, .systemFont(ofSize: 24))
            // Room between sections, so the page runs well past one screen.
            add(String(repeating: "\n", count: 6), .systemFont(ofSize: 24))
        }
        add("End of article. Comments are closed.", .systemFont(ofSize: 20))
        let width = Int(Self.viewport.width), margin: CGFloat = 160
        let bounds = text.boundingRect(with: CGSize(width: CGFloat(width) - 2 * margin, height: 100_000),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        let height = Int(bounds.height) + 200
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text.draw(with: CGRect(x: margin, y: 100, width: CGFloat(width) - 2 * margin, height: CGFloat(height) - 200),
                  options: [.usesLineFragmentOrigin, .usesFontLeading])
        NSGraphicsContext.restoreGraphicsState()
        page = context.makeImage()!
    }

    /// The screen with the page scrolled down by `offset` pixels.
    func frame(id: Int, offset: Int = 0) -> LiveFrame {
        let width = Int(Self.viewport.width), height = Int(Self.viewport.height)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                    | CGBitmapInfo.byteOrder32Little.rawValue)!
        // Core Graphics counts from the bottom: the top of the page sits at the top of the screen when offset is 0.
        context.draw(page, in: CGRect(x: 0, y: CGFloat(height - page.height + offset), width: CGFloat(width), height: CGFloat(page.height)))
        let image = context.makeImage()!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(destination)
        let base = context.data!.assumingMemoryBound(to: UInt8.self)
        let pixels = Array(UnsafeBufferPointer(start: base, count: width * height * 4))
        let signature = Signature.of(bgra: base, width: width, height: height, stride: width * 4)
        let geometry = LiveGeometry(display: CGRect(origin: .zero, size: Self.viewport), pixels: Self.viewport)
        return LiveFrame(id: id, jpeg: data as Data, geometry: geometry, capturedAt: nowMs(), signature: signature,
                         pixels: pixels, width: width, height: height)
    }
}

/// Turns scrolls and page keys into a new picture of the article.
final class ArticleSink: InputSink, @unchecked Sendable {
    private let lock = NSLock()
    private let article: Article, frames: FakeFrames
    private var offset = 0, id = 1, reached = 0
    var furthest: Int { lock.withLock { reached } }

    init(article: Article, frames: FakeFrames) { (self.article, self.frames) = (article, frames) }

    func perform(_ action: InputAction) throws {
        let page = Int(Article.viewport.height) - 80
        let step: Int?
        switch action {
        case .scroll(_, let lines): step = lines * 40
        case .key(let chord) where chord.modifiers.isEmpty && ["pagedown", "space"].contains(chord.key): step = page
        case .key(let chord) where chord.modifiers.isEmpty && chord.key == "pageup": step = -page
        case .key(let chord) where chord.key == "end" || (chord.key == "down" && chord.modifiers == [.cmd]): step = article.maxOffset
        case .key(let chord) where chord.key == "home" || (chord.key == "up" && chord.modifiers == [.cmd]): step = -article.maxOffset
        case .key(let chord) where chord.modifiers.isEmpty && chord.key == "down": step = 40
        case .key(let chord) where chord.modifiers.isEmpty && chord.key == "up": step = -40
        default: step = nil
        }
        guard let step else { return }
        let next: (Int, Int) = lock.withLock {
            offset = min(article.maxOffset, max(0, offset + step))
            reached = max(reached, offset)
            id += 1
            return (id, offset)
        }
        frames.latest = article.frame(id: next.0, offset: next.1)
    }
}
