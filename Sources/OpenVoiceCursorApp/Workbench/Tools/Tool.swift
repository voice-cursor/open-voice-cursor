import Foundation

/// Something Open Voice Cursor can use besides the screen, the mouse and the keyboard.
struct Tool: Identifiable, Equatable {
    struct Fact: Equatable { let name: String, value: String }
    struct Point: Equatable { let symbol: String, title: String, words: String }

    let id: String
    let name: String
    let summary: String
    /// Name of the picture in the app, and the symbol that stands in when there is none.
    let picture: String, symbol: String
    let facts: [Fact]
    let about: String
    let abilities: [Point]
    let steps: [String]
    let access: String
    /// Where it is installed from. Nil while Open Voice Cursor cannot use it yet.
    let store: URL?

    static let all = [chrome]

    static let chrome = Tool(
        id: "chrome", name: "VoiceCursor Chrome Extension", summary: "Reads and works in Chrome pages directly.",
        picture: "ChromeExtension", symbol: "globe",
        facts: [Fact(name: "Works with", value: "Google Chrome"), Fact(name: "Made by", value: "VoiceCursor"),
                Fact(name: "Category", value: "Browser"), Fact(name: "Installs from", value: "Chrome Web Store")],
        about: """
            Open Voice Cursor sees a web page the way you do, as a picture, and works in it with the mouse and the keyboard. \
            With the extension it can also read the page as text and use its links, buttons and fields directly, which helps \
            with long pages, small text and forms.
            """,
        abilities: [
            Point(symbol: "text.alignleft", title: "Read the page", words: "The whole page as exact text with its links, not only the part on the screen."),
            Point(symbol: "cursorarrow.click", title: "Click by element", words: "Presses the link or button itself, not a spot on the screen."),
            Point(symbol: "character.cursor.ibeam", title: "Fill in forms", words: "Puts text straight into the field it belongs to."),
        ],
        steps: ["Press Install. The Chrome Web Store opens in Chrome.",
                "Press Add to Chrome, and confirm.",
                "Come back here. The button changes once the extension is connected.",
                "Ask for something on a page, such as “Sum up this article”."],
        access: "Chrome will ask you to let the extension read and change pages on all websites. You can turn it off or remove it in Chrome at any time.",
        store: nil)
}
