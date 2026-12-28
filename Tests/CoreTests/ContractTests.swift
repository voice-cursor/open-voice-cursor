import XCTest
@testable import OpenVoiceCursorCore

final class ContractTests: XCTestCase {
    func testPackedImage() throws {
        let frame = Frame(id: 1, width: 2, height: 2, pixels: Array(repeating: 1, count: 16), capturedAt: labNow())
        XCTAssertEqual(try XCTUnwrap(frame.cgImage()).bytesPerRow, 8)
        XCTAssertNil(Frame(id: 2, width: Int.max, height: 4, pixels: [], capturedAt: labNow()).cgImage())
    }

    func testProtocolAndInvalidInputs() throws {
        let p = CGPoint(x: 12, y: 45)
        for verb in ["dclick", "double_click"] {
            XCTAssertEqual(try CommandParser.parse("\(verb) 12 45 \"A B\"").get(), .click(p, count: 2, label: "A B"))
        }
        for verb in ["rclick", "right_click"] {
            XCTAssertEqual(try CommandParser.parse("\(verb) 12 45 \"A B\"").get(), .rightClick(p, label: "A B"))
        }
        XCTAssertEqual(try CommandParser.parse("scroll 12 45 -30").get(), .scroll(p, lines: -30))
        XCTAssertEqual(try CommandParser.parse("until 0.6").get(), .waitForChange(max: 0.6))
        for line in ["type \"a\\nb\"", "type \"\\u0001\"", "type \"\\u2028\"", "click 0 1 A",
                     "click 0 1 \"Label\" extra", "click NaN 3 \"Bad\"", "click -1 2 \"Bad\"",
                     "scroll 1 2 0", "scroll 1 2 31", "wait -1", "wait 61", "wait nan", "wait inf",
                     "key cmd+cmd+a", "key F99", "key x y", "look x", "run foo", "done \"x\"\nkey return"] {
            XCTAssertThrowsError(try CommandParser.parse(line).get(), line)
        }
    }

    func testScriptAndCredentialAppsAndDangerousShortcuts() throws {
        for app in ["com.apple.ScriptEditor2", "com.apple.Automator",
                    "com.apple.keychainaccess", "com.apple.Passwords", "com.1password.1password",
                    "com.bitwarden.desktop", "com.apple.SecurityAgent", "com.apple.loginwindow",
                    "com.apple.LocalAuthentication.UIAgent"] {
            XCTAssertTrue(SafetyPolicy.isBlocked(app: app), app)
        }
        for app in ["com.apple.TextEdit", "com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertFalse(SafetyPolicy.isBlocked(app: app), app)
        }
        for chord in ["cmd+shift+q", "shift+cmd+q", "cmd+opt+shift+q", "opt+shift+cmd+q", "ctrl+cmd+q", "cmd+ctrl+q"] {
            XCTAssertTrue(SafetyPolicy.isBlocked(try XCTUnwrap(KeyChord(chord))), chord)
        }
        for chord in ["cmd+t", "cmd+n", "cmd+r", "cmd+tab", "cmd+space", "cmd+return", "shift+return",
                      "cmd+shift+t", "ctrl+tab", "cmd+q", "cmd+opt+escape", "ctrl+opt+r", "return"] {
            XCTAssertFalse(SafetyPolicy.isBlocked(try XCTUnwrap(KeyChord(chord))), chord)
        }
    }

    func testKeyChordAcceptsPunctuationFunctionAndKeypadKeys() throws {
        let same = ["cmd+,": "cmd+comma", "cmd+=": "cmd+equal", "cmd+-": "cmd+minus", "cmd+/": "cmd+slash",
                    "cmd+[": "cmd+bracketleft", "cmd+]": "cmd+bracketright", "cmd+shift+.": "cmd+shift+period",
                    "ctrl+`": "ctrl+grave", "\\": "backslash", ";": "semicolon", "'": "quote", "cmd++": "cmd+plus", "+": "plus"]
        for (typed, named) in same {
            XCTAssertEqual(KeyChord(typed), KeyChord(named), typed)
            XCTAssertNotNil(KeyChord(named), named)
        }
        XCTAssertEqual(KeyChord("cmd++")?.description, "cmd+plus", "a chord reads back the way it parses")
        for text in ["f1", "f12", "shift+f5", "opt+f11", "forwarddelete", "cmd+forwarddelete", "numpad0", "numpad9",
                     "numpadenter", "ctrl+numpaddecimal", "numpadplus", "numpadminus", "numpadmultiply", "numpaddivide"] {
            XCTAssertNotNil(KeyChord(text), text)
        }
        for text in ["f0", "f13", "numpad10", "numpad", "cmd+", "cmd+,,", "+cmd", "cmd+hyper+a", "!", "cmd+shift+q+q", ""] {
            XCTAssertNil(KeyChord(text), text)
        }
        for chord in ["cmd+shift+q", "ctrl+cmd+q"] { XCTAssertTrue(SafetyPolicy.isBlocked(try XCTUnwrap(KeyChord(chord)))) }
    }
}
