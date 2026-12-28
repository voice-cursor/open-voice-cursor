import XCTest
@testable import MacDesktop

final class PermissionsTests: XCTestCase {
    @MainActor func testSettingsLinksArePermissionSpecific() {
        let urls = Access.allCases.map { Permissions.settingsURL(for: $0).absoluteString }
        XCTAssertEqual(Set(urls).count, 3)
        XCTAssertEqual(urls.compactMap { URL(string: $0)?.query },
                       ["Privacy_ScreenCapture", "Privacy_Accessibility", "Privacy_Microphone"])
    }
}
