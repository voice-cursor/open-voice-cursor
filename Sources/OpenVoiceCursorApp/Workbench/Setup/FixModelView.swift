import Providers
import SwiftUI

/// Stands over Home when the model of someone who has been through the setup stops working, mostly because of its key. It asks
/// for that one thing and goes away by itself once the model works.
struct FixModelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    @ObservedObject var board: ServiceBoard
    @State private var key = ""

    private var service: ModelService { model.draft.service }
    private var hasKey: Bool { model.draft.isConnected(environment: model.environment) }
    private var isTyping: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Nothing but a new key can help.
    private var needsNewKey: Bool { service.needsKey && (!hasKey || model.isKeyRefused) }

    /// The title already says that the saved key was refused.
    private var problem: String? { model.isKeyRefused ? board.state(service).problem : board.problem(with: service) }

    var body: some View {
        ZStack {
            Bench.background.opacity(0.7)
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    ServiceMark(service: service)
                    StepHead(title: title, help: help).frame(maxWidth: .infinity, alignment: .leading)
                    CloseButton { place.isSetupClosed = true }
                }
                if service.needsKey { KeyField(service: service, model: model, board: board, key: $key, submit: fix) { fix(found: true) } }
                if !board.isChecking, let problem { ProblemText(words: problem) }
                HStack(spacing: 8) {
                    Button("Use Another Model") { place.show(.models) }.buttonStyle(BenchButton())
                    Spacer()
                    Button(board.isChecking ? "Checking…" : isTyping || needsNewKey ? "Save" : "Try Again") { fix() }
                        .buttonStyle(BenchMainButton(height: 34)).disabled(board.isChecking || needsNewKey && !isTyping)
                }
            }
            .padding(22)
            .frame(width: 460)
            .background(Bench.background, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Bench.line))
            .shadow(color: .black.opacity(0.22), radius: 30, y: 12)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isModal)
        .task { board.refresh(); await model.lookForKey() }
    }

    private var title: String {
        if !service.needsKey || hasKey && !model.isKeyRefused { return "\(board.name(model.draft)) does not work right now" }
        return hasKey ? "Your \(service.name) key no longer works" : "Your \(service.name) key is missing"
    }

    private var help: String {
        if needsNewKey { return hasKey ? "\(service.name) did not accept it. Paste a new one to go on." : "Paste one to go on." }
        return service.needsKey ? "Try again, or paste another key." : "See that its server is running, then try again."
    }

    private func fix() { fix(found: false) }

    private func fix(found: Bool) {
        guard !board.isChecking else { return }
        // Without it the card would go away for as long as the check takes.
        place.isFixing = true
        Task {
            if found { await model.useFoundKey() } else { await board.setUp(service, key: key, model: model.draft.model) }
            if model.vision == .passed { key = "" }
            place.isFixing = false
        }
    }
}

struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Bench.muted)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .help("Close")
        .accessibilityLabel("Close")
    }
}
