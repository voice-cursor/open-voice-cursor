import Providers
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    var showRecordings: () -> Void = {}
    @State var search = ""
    @State var editsFile = false
    /// What is open on the Models page at first.
    var opened: String?
    var choosing = false

    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Bench.line.frame(width: 1)
            ScrollViewReader { view in ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text(isSearching ? "Search results" : editsFile ? "config.json" : place.settings.rawValue)
                            .font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if editsFile, !isSearching { Button("Back to Settings") { editsFile = false }.buttonStyle(BenchButton()) }
                    }
                    if let problem = model.preferencesProblem, !editsFile {
                        Label("config.json cannot be read, so changes here are not saved. \(problem)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Bench.attention).fixedSize(horizontal: false, vertical: true)
                    }
                    page { part in
                        // Its new size is only known after the next layout.
                        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { view.scrollTo(part) } }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 32)
                .frame(maxWidth: 724)
                .frame(maxWidth: .infinity)
            } }
        }
        .task { model.board.refresh() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            SearchField(prompt: "Search settings", text: $search).background(Bench.hover, in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 10)
            ForEach(SettingsPage.allCases, id: \.self) { page in
                let isOn = place.settings == page && !isSearching && !editsFile
                Button { (place.settings, search, editsFile) = (page, "", false) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: page.symbol).font(.system(size: 13)).foregroundStyle(Bench.muted).frame(width: 18)
                        Text(page.rawValue)
                        Spacer(minLength: 0)
                        if needsAttention(page) { Circle().fill(Bench.attention).frame(width: 7, height: 7).accessibilityLabel("Needs attention") }
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                    .background(isOn ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 216)
    }

    /// Something a session cannot start without.
    private func needsAttention(_ page: SettingsPage) -> Bool {
        switch page {
        case .models: return !model.draft.isConnected(environment: model.environment)
        case .permissions: return !model.permissions.isEmpty && !model.hasRequiredAccess
        default: return false
        }
    }

    @ViewBuilder private func page(reveal: @escaping (String) -> Void) -> some View {
        if isSearching {
            let rows = Setting.found(search)
            if rows.isEmpty { Text("No setting matches your search.").foregroundStyle(Bench.muted) } else { card(nil, rows) }
        } else if editsFile { FileEditor(model: model) } else if place.settings == .models {
            ModelsPage(model: model, board: model.board, open: opened, choosing: choosing, reveal: reveal)
        } else {
            if place.settings == .voice { VoicePage(model: model, voices: model.voices) }
            ForEach(place.settings.sections, id: \.rows) { card($0.name, $0.rows.filter { place.settings != .voice || $0 != .speech }) }
            switch place.settings {
            case .permissions: note("It clicks and types without asking, and can send, delete or buy. **Esc** pauses it.")
            default: EmptyView()
            }
        }
    }

    private func note(_ words: LocalizedStringKey) -> some View {
        Text(words).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true).padding(.top, -8)
    }

    private func card(_ title: String?, _ rows: [Setting]) -> some View {
        SettingsCard(title: title) {
            ForEach(rows, id: \.self) { row in
                if row != rows.first { SettingsLine() }
                SettingRow(setting: row, model: model, showRecordings: showRecordings, editFile: { (editsFile, search) = (true, "") },
                           show: { (place.settings, search) = ($0, "") })
            }
        }
    }
}
