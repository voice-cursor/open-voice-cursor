import Foundation

/// Something Open Voice Cursor can use besides the screen, the mouse and the keyboard.
struct Tool: Identifiable, Equatable {
    struct Fact: Equatable { let name: String, value: String }
    struct Point: Equatable { let symbol: String, title: String, words: String }

    let id: String
    let name: String
    let summary: String
    /// Name of the picture in the app, and the symbol that stands in when there is none.
    var picture = ""
    let symbol: String
    let facts: [Fact]
    let about: String
    let abilities: [Point]
    let steps: [String]
    let access: String
    let source: Source

    enum Source: Equatable {
        /// Built in, and off until the user turns it on.
        case builtIn(WritableKeyPath<Preferences, Bool>)
        /// Installed from a store. Nil while Open Voice Cursor cannot use it yet.
        case store(URL?)
    }

    enum State: String { case on = "On", off = "Off", available = "Available", planned = "Coming soon" }

    func state(_ preferences: Preferences) -> State {
        switch source {
        case .builtIn(let setting): preferences[keyPath: setting] ? .on : .off
        case .store(let page): page == nil ? .planned : .available
        }
    }

    static let all = [agents, chrome]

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
        source: .store(nil))

    static let agents = Tool(
        id: "agents", name: "Coding Agents", summary: "Talks to your Codex, Claude Code and Orca sessions.", symbol: "terminal",
        facts: [Fact(name: "Works with", value: "Codex, Claude Code, Orca"), Fact(name: "Made by", value: "Open Voice Cursor"),
                Fact(name: "Category", value: "Development"), Fact(name: "Installs from", value: "Built in")],
        about: """
            Ask what your coding agents are doing, pass a message on, or hand out a new task, all by voice. Open Voice Cursor \
            reaches the sessions directly, in a terminal, an editor or a desktop app. Their windows can stay where they are.
            """,
        abilities: [
            Point(symbol: "list.bullet.rectangle", title: "See how far they are", words: "Which sessions are open, which are working, and what each one did last. The Agents page lists them all."),
            Point(symbol: "arrowshape.turn.up.right", title: "Pass a message on", words: "Your words go into the session you name, also while it is working."),
            Point(symbol: "plus.rectangle.on.rectangle", title: "Hand out a task", words: "Starts a new session in the project you name, or stops one that runs."),
        ],
        steps: ["Turn on the switch at the top of this page.",
                "Use Codex, Claude Code or Orca as you always do. The Agents page shows their sessions.",
                "Say “What are my agents doing?” or “Tell Claude to run the tests again”."],
        access: """
            While this is on and you ask about a session, its name, folder and latest messages go to your model service, with what \
            looks like a key or password hidden. Open Voice Cursor never answers an approval for you, and never deletes a conversation.
            """,
        source: .builtIn(\.codingAgents))
}
