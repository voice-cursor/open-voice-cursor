import AppKit
import XCTest
@testable import OpenVoiceCursorApp

@MainActor final class PermissionGuideTests: XCTestCase {
    private var events: [String] = []
    private var isGranted = false

    private func makeGuide() -> PermissionGuide {
        PermissionGuide(desk: .init(
            system: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1),
            isGranted: { [unowned self] _ in isGranted },
            forget: { [unowned self] in events.append("forget \($0)") },
            enlist: { [unowned self] in events.append("enlist") },
            openSettings: { [unowned self] in events.append("open \($0)") },
            comeBack: { [unowned self] in events.append("back") },
            showsCard: false))
    }

    private func wait(for count: Int) async {
        let limit = ContinuousClock.now + .seconds(5)
        while events.count < count, ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testAnOldGrantIsForgottenOnceAndTheAppComesBackWhenGiven() async {
        let guide = makeGuide()
        guide.show(.accessibility)
        await wait(for: 2)
        XCTAssertEqual(events, ["forget accessibility", "open accessibility"])
        guide.show(.accessibility)
        await wait(for: 3)
        XCTAssertEqual(events.last, "open accessibility")
        XCTAssertEqual(events.count, 3, "a second press must not take away what was just given")
        isGranted = true
        await wait(for: 4)
        XCTAssertEqual(events.last, "back")
        XCTAssertNil(guide.asked)
    }

    func testAGivenPermissionIsLeftAlone() async {
        isGranted = true
        makeGuide().show(.screen)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(events, [])
    }

    func testOnlyListsThatTakeADropOfferADrag() {
        func card(_ permission: Permission, _ minor: Int) -> PermissionGuide.Card? {
            .init(permission, on: OperatingSystemVersion(majorVersion: 27, minorVersion: minor, patchVersion: 0))
        }
        for permission in Permission.required {
            guard case .drag = card(permission, 2) else { return XCTFail("\(permission)") }
            guard case .tell = card(permission, 3) else { return XCTFail("\(permission)") }
        }
        XCTAssertNil(card(.microphone, 2), "macOS asks for the microphone itself")
    }

    func testTheCardWaitsForTheWindowThenStaysOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 949), window = CGRect(x: 300, y: 100, width: 800, height: 700)
        var placement = GuidePlacement()
        XCTAssertNil(placement.frame(over: window, on: screen, now: 0))
        XCTAssertNil(placement.frame(over: window.insetBy(dx: 0, dy: 20), on: screen, now: 0.4))
        XCTAssertNil(placement.frame(over: window, on: screen, now: 0.6))
        XCTAssertEqual(placement.frame(over: window, on: screen, now: 1.2), CGRect(x: 586, y: 116, width: 460, height: 96))
        let low = placement.frame(over: window.offsetBy(dx: 900, dy: -400), on: screen, now: 1.3)!
        XCTAssertTrue(screen.contains(low))
        placement.moved = CGRect(x: 5, y: 5, width: 460, height: 96)
        XCTAssertEqual(placement.frame(over: window, on: screen, now: 2), placement.moved)
    }

    func testTheCardHidesWhileASheetIsOverSystemSettings() {
        func window(_ process: pid_t, _ width: CGFloat, _ height: CGFloat) -> [String: Any] {
            [kCGWindowOwnerPID as String: process, kCGWindowLayer as String: 0,
             kCGWindowBounds as String: ["X": 10, "Y": 20, "Width": width, "Height": height] as [String: CGFloat]]
        }
        let main = window(7, 800, 700), sheet = window(7, 260, 240), other = window(8, 900, 900)
        XCTAssertEqual(GuidePlacement.window(in: [other, main], of: 7, top: 1000), CGRect(x: 10, y: 280, width: 800, height: 700))
        XCTAssertNil(GuidePlacement.window(in: [sheet, main], of: 7, top: 1000))
        XCTAssertNil(GuidePlacement.window(in: [other], of: 7, top: 1000))
    }

    func testTheCardIsDrawn() throws {
        for dark in [false, true] {
            let size = try render(PermissionGuideView(card: .drag("Drag Open Voice Cursor to the list above so it can click and type"),
                                                      back: {}, move: { _ in }), dark: dark, name: "guide-\(dark ? "dark" : "light")")
            XCTAssertEqual(size, GuidePlacement.size)
        }
    }
}
