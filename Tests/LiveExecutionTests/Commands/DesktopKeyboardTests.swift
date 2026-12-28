import Foundation
import Testing
@testable import LiveExecution

internal struct DesktopKeyboardTests {
    @Test internal func separatesSyntaxFromAuthority() throws {
        let decoder = JSONDecoder()
        for (key, value) in [("enter", "return"), ("return", "return"), ("cmd+a", "cmd+a"),
                             ("alt+shift+left", "alt+shift+left"), ("cmd+[", "cmd+["), ("delete", "delete")] {
            let step = try decoder.decode(DesktopStep.self, from: JSONEncoder().encode(["key", key]))
            #expect(step == .key(value))
        }
        for key in ["", "cmd+", "cmd+cmd+a", "ctrl", "return+a", "enter\n"] {
            let line = try JSONEncoder().encode(["key", key])
            #expect(throws: (any Error).self) { try decoder.decode(DesktopStep.self, from: line) }
        }
    }

    @Test internal func neverActivatesAnUnverifiedField() {
        let keyboard = DesktopKeyboard()
        #expect(keyboard.permission(for: "return") == .verifyActivation)
        #expect(keyboard.permission(for: "cmd+return") == .verifyActivation)
        #expect(keyboard.permission(for: "cmd+shift+t") == .review)
        #expect(keyboard.permission(for: "cmd+option+unknown") == .blocked)
        #expect(keyboard.permission(for: "a") == .edit)
        #expect(keyboard.permission(for: "cmd+a") == .edit)
        #expect(keyboard.permission(for: "shift+left") == .edit)
        #expect(keyboard.permission(for: "cmd+l") == .navigate)
        // A shortcut is not refused for what it might do: quitting or pasting is the model's call.
        #expect(keyboard.permission(for: "cmd+q") != .blocked)
        #expect(keyboard.permission(for: "cmd+v") != .blocked)
    }

    @Test internal func oneFocusCanReceiveOrdinaryKeysWithoutRemoteReview() {
        let keys = DesktopKeyboard()
        for chord in ["a", "8", "cmd+a", "delete", "shift+left", "alt+right"] {
            #expect(keys.permission(for: chord) == .edit)
        }
        for chord in ["cmd+return", "return", "cmd+w", "cmd+q", "ctrl+cmd+q", "cmd+v", "ctrl+g"] {
            #expect(keys.permission(for: chord) != .edit)
        }
    }
}
