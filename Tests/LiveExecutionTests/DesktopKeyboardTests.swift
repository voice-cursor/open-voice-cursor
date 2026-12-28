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
            #expect(keys.canEditLocally(chord))
        }
        for chord in ["cmd+return", "return", "cmd+w", "cmd+q", "ctrl+cmd+q", "cmd+v", "ctrl+g"] {
            #expect(!keys.canEditLocally(chord))
        }
        for chord in ["a", "cmd+a", "left", "right", "shift+left"] {
            #expect(keys.keepsFocus(chord))
        }
        for chord in ["tab", "cmd+l", "cmd+t", "return", "cmd+tab"] {
            #expect(!keys.keepsFocus(chord))
        }
    }

    @Test internal func activationRequiresExactReadbackAndTrustedDestination() {
        let field = DesktopKeyboard()
        #expect(field.permitsActivation(.location, typed: "https://example.org", current: "https://example.org"))
        #expect(field.permitsActivation(.search, typed: "编辑 测试", current: "编辑 测试"))
        #expect(!field.permitsActivation(.other, typed: "hello", current: "hello"))
        #expect(!field.permitsActivation(.location, typed: "first", current: "second"))
        #expect(!field.permitsActivation(.search, typed: nil, current: nil))
        for text in ["", "file:///tmp", "javascript:alert(1)", "mailto:me", "app://action", "data:text/plain,x",
                     "https://foo@bar.com", "https://user:pw@site.org", " //host", "https://localhost:80"] {
            #expect(!field.permitsActivation(.location, typed: text, current: text))
        }
    }
}

extension DesktopKeyboardTests {
    @Test internal func onlyEditorMotionCanLeadTheMatchingStream() {
        let policy = DesktopKeyboard()
        for key in ["shift+left", "right", "up", "shift+down", "home", "end"] {
            #expect(policy.isEditorMotion(key))
        }
        for key in ["return", "tab", "cmd+l", "a", "shift+b", "delete", "cmd+v", "ctrl+left", "esc"] {
            #expect(!policy.isEditorMotion(key))
        }
    }
}
