import Providers
import SwiftUI

// MARK: Choosing a model

struct ModelList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var board: ServiceBoard
    /// Nil shows the models of every connected service.
    var only: ModelService?
    let close: () -> Void
    @State private var search = ""

    private var words: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func models(_ service: ModelService) -> [ServiceDirectory.Model] {
        var all = board.state(service).models ?? []
        // One typed by hand is not in any list.
        if service == model.draft.service, !model.draft.model.isEmpty, !all.contains(where: { $0.id == model.draft.model }) {
            all.insert(.init(id: model.draft.model), at: 0)
        }
        return words.isEmpty ? all : all.filter { ($0.name + " " + $0.id).localizedCaseInsensitiveContains(words) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(prompt: "Search, or type the name of any model", text: $search).padding(.horizontal, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(only.map { [$0] } ?? board.connected) { service in group(service) }
                    if only == nil, board.connected.isEmpty { Text("Connect a provider below first.").foregroundStyle(Bench.muted).padding(10) }
                }
                .padding(6)
            }
            .frame(height: only == nil ? 260 : 190)
        }
        .task(id: board.connected) { await board.listAll() }
    }

    @ViewBuilder private func group(_ service: ModelService) -> some View {
        let found = models(service)
        Text(service.name).font(Bench.small).foregroundStyle(Bench.muted).padding(EdgeInsets(top: 8, leading: 10, bottom: 3, trailing: 10))
        if board.state(service).models == nil {
            Text(board.state(service).problem ?? "Looking for models…").foregroundStyle(Bench.muted).padding(.horizontal, 32).padding(.vertical, 5)
        }
        // Two services can have a model of the same name.
        ForEach(found.map { Listed(service: service.id, model: $0) }) { listed in
            let entry = listed.model
            ModelEntry(name: entry.name, note: note(service, entry), isOn: service == model.draft.service && entry.id == model.draft.model) {
                choose(service, entry)
            }
        }
        if !words.isEmpty, !found.contains(where: { $0.id == words }) {
            ModelEntry(name: "Use “\(words)”", note: "", isOn: false) { choose(service, .init(id: words)) }
        }
    }

    private struct Listed: Identifiable {
        let service: String, model: ServiceDirectory.Model
        var id: String { service + " " + model.id }
    }

    private func note(_ service: ModelService, _ entry: ServiceDirectory.Model) -> String {
        if board.isMissed(service, entry.id) { return "Failed its check" }
        return service == .openAI && entry.id == ProviderDraft.defaultModel ? "Recommended" : ""
    }

    private func choose(_ service: ModelService, _ entry: ServiceDirectory.Model) {
        close()
        Task { await board.use(.init(service: service, model: entry)) }
    }
}

private struct ModelEntry: View {
    let name: String, note: String, isOn: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(isOn ? 1 : 0).frame(width: 12)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(note).foregroundStyle(Bench.muted).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(isHovering ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
