import AppKit
import SwiftUI

struct InstructionsEditor: View {
    @ObservedObject var model: AppModel
    let close: () -> Void
    @State private var text = ""

    private var fits: Bool { text.utf8.count <= Preferences.instructionLimit }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            PlainEditor(text: $text, font: Bench.body).frame(height: 180).onAppear { text = model.preferences.instructions }
            HStack {
                if !fits { Text("Custom instructions can hold at most 32,768 bytes.").foregroundStyle(Bench.bad) }
                Spacer()
                Button("Cancel", action: close).buttonStyle(BenchButton())
                Button("Save") {
                    model.change { $0.instructions = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                    close()
                }
                .buttonStyle(BenchButton()).disabled(!fits)
            }
        }
    }
}

/// The settings file itself.
struct FileEditor: View {
    @ObservedObject var model: AppModel
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("~/.config/open-voice-cursor/config.json").font(Bench.mono).foregroundStyle(Bench.muted).textSelection(.enabled)
            PlainEditor(text: $text, font: Bench.mono).frame(height: 330)
            HStack {
                if let problem { Text(problem).foregroundStyle(Bench.bad).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.preferencesFile()]) }.buttonStyle(BenchButton())
                Button("Save") { problem = model.savePreferences(text) }.buttonStyle(BenchButton())
            }
            Text("Saving applies it, here or in your own editor. Your API key stays in the Keychain and is never written here.").foregroundStyle(Bench.muted)
        }
        .onAppear(perform: read)
        .onChange(of: model.preferences) { read() }
    }

    private func read() {
        // The file as it stands, also when it cannot be read as settings yet.
        text = (try? String(contentsOf: model.preferencesFile(), encoding: .utf8)) ?? model.preferences.text
        problem = model.preferencesProblem
    }
}

private struct PlainEditor: View {
    @Binding var text: String
    let font: Font

    var body: some View {
        TextEditor(text: $text).font(font).scrollContentBackground(.hidden).padding(8)
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
    }
}
