import AppKit
import CodingAgents
import SwiftUI

/// One session: what was said last, and a field to say something to it.
struct AgentPage: View {
    let id: String
    @ObservedObject var place: BenchPlace
    @ObservedObject var board: AgentBoard
    @State private var draft = ""
    @State private var hasCopied = false

    private var talk: AgentConversation? { board.talks[id] }

    var body: some View {
        let session = board.find(id)
        VStack(alignment: .leading, spacing: 0) {
            header(session)
            transcript
            composer
        }
        .task(id: id) {
            while !Task.isCancelled {
                if NSApp?.occlusionState.contains(.visible) == true {
                    await board.read(id)
                    await board.lookForOpen(after: 4)
                }
                try? await Task.sleep(for: .seconds(board.find(id)?.state == .closed ? 20 : 5))
            }
        }
    }

    private func header(_ session: AgentSummary?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Button { place.page = .agents } label: { Label("Agents", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(Bench.muted).accessibilityLabel("Back to Agents")
                Text(session?.title ?? "Session").font(.system(size: 18, weight: .semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                if let session {
                    HStack(spacing: 8) {
                        if session.state != .closed { StatusWord(words: session.state.words, color: session.state.color) }
                        Text([session.place, session.folder].filter { !$0.isEmpty }.joined(separator: "  ·  ")).lineLimit(1).truncationMode(.middle)
                    }
                    .foregroundStyle(Bench.muted)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                if talk?.canStop == true { Button("Stop") { Task { await board.stop(id) } }.buttonStyle(BenchButton()) }
                if let command = talk?.command {
                    Button(hasCopied ? "Copied" : "Copy Resume Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        hasCopied = true
                    }
                    .buttonStyle(BenchButton()).help(command)
                }
                if let app = talk?.opensIn { Button("Open in \(app)") { board.show(id) }.buttonStyle(BenchButton()) }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 18)
        .overlay(alignment: .bottom) { Bench.line.frame(height: 1) }
    }

    private var transcript: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let problem = talk?.problem { ProblemText(words: problem) }
                else if let talk, talk.lines.isEmpty { Text("Nothing was said yet.").foregroundStyle(Bench.muted) }
                else if talk == nil { Text("Reading…").foregroundStyle(Bench.muted) }
                ForEach(Array((talk?.lines ?? []).enumerated()), id: \.offset) { _, line in AgentLine(line: line) }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    @ViewBuilder private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let news = board.news[id] { Text(news).font(Bench.small).foregroundStyle(Bench.muted) }
            if let refusal = talk?.refusal {
                Text("No message can be sent now: \(refusal).").foregroundStyle(Bench.muted).textSelection(.enabled)
            } else {
                HStack(spacing: 8) {
                    TextField("Message", text: $draft, prompt: mutedText("Say something to this session")).modifier(BenchField()).onSubmit(send)
                    Button(board.isSending ? "Sending…" : "Send", action: send).buttonStyle(BenchMainButton(height: 30))
                        .disabled(board.isSending || talk == nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
    }

    private func send() {
        let words = draft
        Task { if await board.send(words, to: id), draft == words { draft = "" } }
    }
}

private struct AgentLine: View {
    let line: AgentConversation.Line

    var body: some View {
        switch line.speaker {
        case .user:
            Text(verbatim: line.text).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 10)
                .background(Bench.hover, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 80).accessibilityLabel("You: \(line.text)")
        case .agent: Text(verbatim: line.text).textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
        case .action:
            Text(verbatim: line.text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Bench.muted).lineLimit(1).truncationMode(.tail)
        case .question: Label { Text(verbatim: line.text) } icon: { Image(systemName: "questionmark.bubble") }.foregroundStyle(Bench.attention)
        case .status: Text(verbatim: line.text).font(Bench.small).foregroundStyle(Bench.muted)
        }
    }
}
