// Works another app's controls through Accessibility, the way the benchmark hands a task to an agent.
//
//   ax <pid> tree               print the controls and their text (menus left out)
//   ax <pid> menu <title>       choose a menu item, from the menu bar or the app's menu bar extra
//   ax <pid> press <title>      press the first button whose title or description contains the text
//   ax <pid> fill <text>        put the text into the app's first text field
//   ax <pid> submit <text> [field]   click the first text field, or the one with that label, type the text on the
//                               keyboard and press Return
//   ax <pid> watch              print the time and kind of every click, scroll and key, and the process that made
//                               it (0 is a person's hand). Never which key. Runs until it is stopped.
//
// press and submit print the time at which they sent the request, in seconds since 1970.
//
// Exits 0 when the control was found and did what was asked. The terminal that runs it needs Accessibility.
import AppKit

let words = CommandLine.arguments
guard words.count > 2, let pid = pid_t(words[1]) else {
    print("usage: ax <pid> tree | menu <title> | press <title> | fill <text> | submit <text> | watch"); exit(2)
}
let app = AXUIElementCreateApplication(pid)
let text = words.count > 3 ? words[3] : "", wanted = words.count > 4 ? words[4] : ""

func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
}
func role(_ element: AXUIElement) -> String { value(element, "AXRole") as? String ?? "" }
func label(_ element: AXUIElement) -> String {
    ["AXTitle", "AXDescription", "AXPlaceholderValue"].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty }.joined(separator: " | ")
}
/// The first element, top down, that passes the test.
func find(_ root: AXUIElement, depth: Int = 0, skip: String = "", _ test: (AXUIElement) -> Bool) -> AXUIElement? {
    if test(root) { return root }
    guard depth < 30, skip.isEmpty || role(root) != skip else { return nil }
    for child in value(root, "AXChildren") as? [AXUIElement] ?? [] {
        if let hit = find(child, depth: depth + 1, skip: skip, test) { return hit }
    }
    return nil
}
func finish(_ done: Bool, _ problem: String) -> Never {
    if !done { print(problem) }
    exit(done ? 0 : 1)
}
func press(_ element: AXUIElement) -> Bool { AXUIElementPerformAction(element, "AXPress" as CFString) == .success }

guard AXIsProcessTrusted() else { print("the terminal needs Accessibility"); exit(3) }
switch words[2] {
case "tree":
    _ = find(app, skip: "AXMenuBar") { element in
        let line = [role(element), label(element), value(element, "AXValue") as? String ?? ""].filter { !$0.isEmpty }
        if line.count > 1 || line.first?.hasPrefix("AXText") == true { print(line.joined(separator: "\t")) }
        return false
    }
case "menu":
    for bar in ["AXExtrasMenuBar", "AXMenuBar"] {
        guard let root = value(app, bar) else { continue }
        if let item = find(root as! AXUIElement, { role($0) == "AXMenuItem" && label($0).hasPrefix(text) }) {
            finish(press(item), "the menu item \(text) did not answer")
        }
    }
    finish(false, "no menu item \(text)")
case "press":
    guard let button = find(app, skip: "AXMenuBar", { role($0) == "AXButton" && label($0).contains(text) }) else {
        finish(false, "no button \(text)")
    }
    print(Date().timeIntervalSince1970)
    finish(press(button), "the button \(text) did not answer")
case "fill":
    guard let field = find(app, skip: "AXMenuBar", { ["AXTextField", "AXTextArea"].contains(role($0)) }) else {
        finish(false, "no text field")
    }
    AXUIElementSetAttributeValue(field, "AXFocused" as CFString, kCFBooleanTrue)
    let set = AXUIElementSetAttributeValue(field, "AXValue" as CFString, text as CFString) == .success
    Thread.sleep(forTimeInterval: 0.3)
    finish(set && value(field, "AXValue") as? String == text, "the text field did not take the text")
case "submit":
    // For a field that ignores a value set from outside. Keys go to whoever has the focus, so check that first.
    guard let field = find(app, skip: "AXMenuBar", { ["AXTextField", "AXTextArea"].contains(role($0)) && (wanted.isEmpty || label($0).contains(wanted)) }) else {
        finish(false, "no text field \(wanted)")
    }
    var origin = CGPoint.zero, size = CGSize.zero
    if let at = value(field, "AXPosition"), let by = value(field, "AXSize") {
        AXValueGetValue(at as! AXValue, .cgPoint, &origin); AXValueGetValue(by as! AXValue, .cgSize, &size)
    }
    let middle = CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: middle, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.05)
    }
    Thread.sleep(forTimeInterval: 0.5)
    func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], typing: [UniChar] = []) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = flags
            if !typing.isEmpty { event?.keyboardSetUnicodeString(stringLength: typing.count, unicodeString: typing) }
            event?.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.02)
    }
    func held() -> String { value(field, "AXValue") as? String ?? "" }
    // A panel can hold the keyboard while another app stays in front, so the system's idea of the focus does not
    // help. One letter that arrives does.
    let before = held()
    key(0, typing: Array("x".utf16))
    for _ in 0..<20 where held() == before { Thread.sleep(forTimeInterval: 0.1) }
    guard held() != before else { finish(false, "the text field does not take the keyboard") }
    key(0, .maskCommand)  // Command-A, so that what is there is replaced
    for character in text { key(0, typing: Array(String(character).utf16)) }
    for _ in 0..<20 where held() != text { Thread.sleep(forTimeInterval: 0.1) }
    guard held() == text else { finish(false, "the text field holds: \(held())") }
    print(Date().timeIntervalSince1970)
    key(36)
    for _ in 0..<10 where held() == text { Thread.sleep(forTimeInterval: 0.1) }
    finish(held() != text, "the text was typed but not sent")
case "watch":
    setvbuf(stdout, nil, _IOLBF, 0)
    let kinds: [CGEventType: String] = [.leftMouseDown: "click", .rightMouseDown: "click", .scrollWheel: "scroll", .keyDown: "key"]
    let mask = kinds.keys.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
        let name = [CGEventType.scrollWheel: "scroll", .keyDown: "key"][type] ?? "click"
        print(Date().timeIntervalSince1970, name, event.getIntegerValueField(.eventSourceUnixProcessID))
        return Unmanaged.passUnretained(event)
    }, userInfo: nil) else { finish(false, "the terminal may not listen to input") }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CFRunLoopRun()
default:
    print("unknown command \(words[2])"); exit(2)
}
