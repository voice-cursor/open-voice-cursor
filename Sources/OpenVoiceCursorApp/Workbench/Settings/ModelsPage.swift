import Providers
import SwiftUI

/// Which model works, and the services it can come from.
struct ModelsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// The service whose details are open, or `adding`.
    @State var open: String?
    @State var choosing = false
    /// Brings a part of the page into view.
    var reveal: (String) -> Void = { _ in }

    static let adding = "+"
    static let top = "in use"

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            inUse.id(Self.top)
            SettingsCard(title: "Providers") { rows(board.others) }
            SettingsCard(title: "On this Mac", note: "Your screen stays here. Slower than cloud models.") { rows(board.local) }
            SettingsCard(title: "Your own") {
                Disclosure(isOpen: open == Self.adding, toggle: { toggle(Self.adding) }) {
                    Image(systemName: "plus").frame(width: 28, height: 28).background(Bench.hover, in: RoundedRectangle(cornerRadius: 7))
                    SettingsText(title: "Add another provider", help: "Any server with an OpenAI or Anthropic compatible API")
                } details: { AddServer(board: board) { open = $0 } }
                .id(Self.adding)
            }
        }
        .onChange(of: open) { if let open { reveal(open) } }
        // Words about a problem are added at the end, which can be out of view.
        .onChange(of: open.flatMap { $0 == Self.adding ? board.findProblem : board.states[$0]?.problem }) { _, problem in
            if let open, problem != nil { reveal(open) }
        }
        .onChange(of: choosing) { if choosing { reveal(Self.top) } }
        .task {
            // The field for a new key is what the user came for.
            if open == nil, model.isKeyRefused { open = model.draft.service.id }
            board.refresh()
            await model.lookForKey()
            // While the page is open, a server that is started shows up by itself.
            while !Task.isCancelled {
                await board.lookForServers()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    private func toggle(_ id: String) { open = open == id ? nil : id }

    // MARK: The model in use

    private var inUse: some View {
        SettingsCard(title: "In use") {
            let service = board.trying?.service ?? model.draft.service
            Button { choosing.toggle() } label: {
                HStack(spacing: 12) {
                    ServiceMark(service: service)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(board.trying?.model.name ?? board.name(model.draft)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        standing(service)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(choosing ? "Close" : "Change").padding(.horizontal, 10).frame(height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Bench.line))
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the models you can choose.")
            if let problem = board.problem ?? failure { ProblemText(words: problem).padding([.horizontal, .bottom], 14) }
            if choosing {
                SettingsLine()
                ModelList(model: model, board: board) { choosing = false }
            }
            SettingsLine()
            SettingRow(setting: .effort, model: model)
            if service == .openAI {
                SettingsLine()
                SettingRow(setting: .fast, model: model)
            }
        }
    }

    private var failure: String? { if case .failed(let problem) = model.vision, board.trying == nil { return problem } else { return nil } }

    @ViewBuilder private func standing(_ service: ModelService) -> some View {
        let place = service.isOnThisMac ? "\(service.name) on this Mac" : service.name
        if board.trying != nil || model.vision == .checking { StatusWord(words: "Checking that it can find things on a screen…", color: Bench.attention) }
        else if !model.draft.isConnected(environment: model.environment) { StatusWord(words: "Not connected", color: Bench.muted) }
        else if failure != nil { StatusWord(words: "Not working", color: Bench.bad) }
        else if model.vision == .passed { StatusWord(words: "Ready · \(place)") }
        else { StatusWord(words: "Checked at the next start · \(place)", color: Bench.muted) }
    }

    // MARK: Services

    private func rows(_ services: [ModelService]) -> some View {
        ForEach(services) { service in
            if service != services.first { SettingsLine() }
            let state = board.state(service)
            let canOpen = state.isConnected || !service.needsKey || open == service.id
            Disclosure(isOpen: open == service.id, showsArrow: canOpen, toggle: { toggle(service.id) }) {
                ServiceMark(service: service)
                SettingsText(title: service.name)
                if state.isBusy { StatusWord(words: "Checking…", color: Bench.attention) }
                else if service.isKnown, !service.needsKey { StatusWord(words: state.isConnected ? "Running" : "Not running", color: state.isConnected ? Bench.good : Bench.muted) }
                else if service == model.draft.service, model.isKeyRefused { StatusWord(words: "Key not accepted", color: Bench.bad) }
                else if state.isConnected { StatusWord(words: "Connected") }
                else if !canOpen { Button("Connect") { open = service.id }.buttonStyle(BenchButton()) }
            } details: {
                if service.isKnown, !service.needsKey { ServerDetails(service: service, board: board) } else {
                    KeyDetails(service: service, model: model, board: board) { choosing = true }
                }
            }
            .id(service.id)
        }
    }
}
