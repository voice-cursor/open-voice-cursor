// A dialog of a process without a Dock icon or a menu bar, as file pickers and helpers show them.
// usage: dialog <file>   writes "exported" to the file when Export is pressed. Closes by itself after five minutes.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let alert = NSAlert()
alert.messageText = "Export Image as JPEG"
alert.informativeText = "Quality: 85 percent"
alert.addButton(withTitle: "Cancel")
alert.addButton(withTitle: "Export")
alert.window.title = "Export Image as JPEG"
alert.window.level = .floating
Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { _ in exit(1) }
RunLoop.main.add(Timer(timeInterval: 300, repeats: false) { _ in exit(1) }, forMode: .modalPanel)
if alert.runModal() == .alertSecondButtonReturn {
    try? "exported\n".write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
}
