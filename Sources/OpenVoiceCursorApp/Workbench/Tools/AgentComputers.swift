import CodingAgents
import SwiftUI

/// The other computers whose coding agents can be used. One is tried before it is added.
struct AgentComputers: View {
    @ObservedObject var model: AppModel
    @State private var typed = ""
    @State private var isChecking = false
    @State private var result: (isGood: Bool, words: String)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("If your agents run on a server or in a virtual machine, add it by the name you use after ssh. It has to let you in without a password.")
                .foregroundStyle(Bench.muted).lineSpacing(3)
            if !model.preferences.agentComputers.isEmpty { list }
            HStack(spacing: 8) {
                TextField("Computer", text: $typed, prompt: Text("devbox or me@192.168.1.20").foregroundStyle(Bench.muted)).modifier(BenchField())
                    .accessibilityLabel("Name of the computer").onSubmit(add)
                Button(isChecking ? "Connecting…" : "Add", action: add).buttonStyle(BenchButton())
                    .disabled(isChecking || typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let result {
                if result.isGood { Text(result.words).foregroundStyle(Bench.muted) } else { ProblemText(words: result.words) }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.preferences.agentComputers.enumerated()), id: \.element) { index, name in
                if index > 0 { Bench.line.frame(height: 1) }
                HStack(spacing: 10) {
                    Image(systemName: "server.rack").foregroundStyle(Bench.muted).accessibilityHidden(true)
                    Text(name).font(Bench.strong)
                    Spacer()
                    Button("Remove") { model.change { $0.agentComputers.removeAll { $0 == name } }; result = nil }.buttonStyle(BenchButton())
                        .accessibilityLabel("Remove \(name)")
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
    }

    private func add() {
        guard !isChecking else { return }
        (isChecking, result) = (true, nil)
        Task {
            let checked = await CodingAgents.check(typed)
            isChecking = false
            result = (checked.name != nil, checked.words)
            guard let name = checked.name else { return }
            typed = ""
            model.change { if !$0.agentComputers.contains(name) { $0.agentComputers.append(name) } }
        }
    }
}
