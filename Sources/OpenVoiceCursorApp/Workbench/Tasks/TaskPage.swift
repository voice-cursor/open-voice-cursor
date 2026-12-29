import AppKit
import LiveEngine
import Providers
import SwiftUI

// MARK: One task

/// What the model was told and what it sent back.
struct TaskPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var history: TaskHistory
    @ObservedObject var place: BenchPlace
    let id: String
    /// Sends the words of the task once more.
    var again: (String) -> Void = { _ in }
    @State private var request = 0
    @State private var command = 0
    @State private var hasCopied = false

    var body: some View {
        if let task = history[id] { page(task) } else {
            VStack(spacing: 10) {
                Text("This task is no longer kept.").foregroundStyle(Bench.muted)
                Button("All Tasks") { place.page = .tasks }.buttonStyle(BenchButton())
            }
        }
    }

    private func page(_ task: TaskRecord) -> some View {
        VStack(spacing: 0) {
            head(task)
            Bench.line.frame(height: 1)
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if task.requests.isEmpty {
                            Text(task.state == .working ? "Waiting for the first command." : "No command was sent.").foregroundStyle(Bench.muted)
                        } else if place.tab == .commands { commands(task) } else { prompts(task) }
                    }
                    .padding(EdgeInsets(top: 20, leading: 24, bottom: 20, trailing: 24))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if let shown = chosen(task) {
                    Bench.line.frame(width: 1)
                    side(shown, task).frame(width: 320)
                }
            }
        }
    }

    private func chosen(_ task: TaskRecord) -> TaskRecord.Request? { task.requests.indices.contains(request) ? task.requests[request] : task.requests.first }

    private func head(_ task: TaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { place.page = .tasks } label: { Label("Tasks", systemImage: "arrow.left") }.buttonStyle(.plain).foregroundStyle(Bench.muted)
                Text("/").foregroundStyle(Bench.muted)
                Text(verbatim: task.said).font(.system(size: 14, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(verbatim: [task.state.title, task.seconds.map(Self.seconds), task.cost.isEmpty ? nil : task.cost, task.started.formatted(date: .omitted, time: .shortened)]
                    .compactMap { $0 }.joined(separator: " · ")).font(Bench.small).foregroundStyle(Bench.muted).fixedSize()
                    .help(Self.costNote(task.spent))
                Spacer(minLength: 0)
                Button { again(task.said) } label: { Label("Run Again", systemImage: "arrow.clockwise") }.buttonStyle(BenchButton())
                    .disabled(model.opening || model.hud.isActive || task.said.isEmpty)
                    .help("Starts at once with the same words, on what is on the screen now.")
                Button { copy(task) } label: { Label(hasCopied ? "Copied" : "Copy Trace", systemImage: "doc.on.doc") }.buttonStyle(BenchButton())
            }
            .frame(height: 48)
            HStack(spacing: 20) {
                ForEach(BenchPlace.Tab.allCases, id: \.self) { tab in
                    let isOn = place.tab == tab
                    Button { place.tab = tab } label: {
                        Text(tab.rawValue).foregroundStyle(isOn ? Bench.text : Bench.muted)
                            .frame(height: 34)
                            .overlay(alignment: .bottom) { (isOn ? Bench.text : .clear).frame(height: 2) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 24)
    }

    private func copy(_ task: TaskRecord) {
        NSPasteboard.general.clearContents()
        hasCopied = NSPasteboard.general.setString(task.trace, forType: .string)
    }

    /// What the amount leaves out.
    static func costNote(_ spent: TaskSpending?) -> String {
        guard let spent, spent.counted > 0 else { return "" }
        let base = spent.dollars == nil ? "Tokens as the service counted them. The price of this model is not known."
            : "Estimated from list prices of \(ModelPrice.asOf)."
        let open = spent.requests - spent.counted
        return base + " Voice and checks are not included." + (open > 0 ? " Requests cut off without a count: \(open)." : "")
    }

    static func noteTitle(_ state: TaskRecord.State) -> String {
        switch state {
        case .working, .finished: return "Answer"
        case .asked: return "Question"
        case .paused, .stopped, .failed: return "Why it stopped"
        }
    }

    /// `first command after 0.9 s · 3 commands, 1 not sent · 12,300 tokens · $0.018`
    static func summary(_ request: TaskRecord.Request) -> String {
        let count = request.commands.count, lost = request.commands.filter { ["not sent", "interrupted"].contains($0.outcome) }.count
        var parts = [request.first.map { "first command after \(seconds($0))" },
                     "\(count) command\(count == 1 ? "" : "s")" + (lost > 0 ? ", \(lost) not carried out" : "")]
        if let spent = request.spent, spent.counted > 0 {
            parts.append(TaskSpending.count(spent.input + spent.output) + " tokens")
            parts.append(spent.dollars.map(TaskSpending.money))
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    static func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }

    // MARK: Commands

    @ViewBuilder private func commands(_ task: TaskRecord) -> some View {
        if let note = task.note, !note.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.noteTitle(task.state)).font(Bench.small).foregroundStyle(task.state == .failed ? Bench.bad : Bench.muted)
                Text(verbatim: note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        TaskTimeline(task: task, chosen: request) { (request, command) = ($0, 0) }
        ForEach(Array(task.requests.enumerated()), id: \.offset) { index, item in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Request \(index + 1)").font(Bench.strong)
                    Text(verbatim: Self.summary(item)).font(Bench.small).foregroundStyle(Bench.muted).help(Self.costNote(item.spent))
                }
                VStack(spacing: 0) {
                    ForEach(Array(item.commands.enumerated()), id: \.offset) { number, line in
                        let isOn = request == index && command == number
                        Button { (request, command) = (index, number) } label: {
                            HStack(spacing: 12) {
                                Text(Self.seconds(line.at)).foregroundStyle(Bench.muted).frame(width: 52, alignment: .leading)
                                Text(verbatim: line.line).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(line.outcome).font(Bench.small).foregroundStyle(line.outcome == "sent" ? Bench.muted : Bench.attention)
                            }
                            .font(Bench.mono)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(isOn ? Bench.hover : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                .background(Bench.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
            }
        }
    }

    // MARK: Prompts

    @ViewBuilder private func prompts(_ task: TaskRecord) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(task.requests.indices, id: \.self) { index in
                    BenchPill(words: "Request \(index + 1)", isOn: request == index) { (request, command) = (index, 0) }
                }
            }
            .padding(1)
        }
        if let shown = chosen(task) {
            text("Message", "sent with this request", shown.message)
            text("Reply", "one command a line", shown.commands.map(\.line).joined(separator: "\n"))
            text("Instructions", "the same for every request", EngineSession.instructions(for: EngineSettings(model.preferences)))
        }
    }

    private func text(_ title: String, _ note: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(Bench.strong)
                Text(note).font(Bench.small).foregroundStyle(Bench.muted)
            }
            Text(verbatim: words).font(Bench.mono).lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                .background(Bench.card, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
        }
    }

    // MARK: Screen

    private func side(_ shown: TaskRecord.Request, _ task: TaskRecord) -> some View {
        let line = place.tab == .commands && shown.commands.indices.contains(command) ? shown.commands[command] : nil
        var facts: [(String, String)] = line.map { [("Command", $0.line), ("Sent at", Self.seconds($0.at))] + ($0.took.map { [("Took", Self.seconds($0))] } ?? []) } ?? [("Model", shown.model), ("Thinking effort", shown.effort)]
        if let receipt = line?.receipt, !receipt.isEmpty { facts.append(("Told the model", receipt)) }
        if !shown.app.isEmpty { facts.append(("In front", shown.app)) }
        if let spent = shown.spent, spent.counted > 0 {
            facts.append(("Tokens in", TaskSpending.count(spent.input) + (spent.cached > 0 ? ", \(TaskSpending.count(spent.cached)) cached" : "")))
            facts.append(("Tokens out", TaskSpending.count(spent.output)))
            if let dollars = spent.dollars { facts.append(("Estimated cost", TaskSpending.money(dollars))) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let picture = history.picture(of: shown, in: task).flatMap(NSBitmapImageRep.init(data:)) {
                    ScreenPicture(picture: picture, spot: line.flatMap { Self.spot($0.line) })
                    Text("The picture sent with this request").font(Bench.small).foregroundStyle(Bench.muted)
                } else {
                    Text("The picture is no longer kept.").font(Bench.small).foregroundStyle(Bench.muted)
                }
                Bench.line.frame(height: 1)
                ForEach(facts, id: \.0) { name, value in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(name).foregroundStyle(Bench.muted).frame(width: 104, alignment: .leading)
                        Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(16)
        }
        .background(Bench.card)
    }

    /// The point a command names first, in pixels of the picture.
    static func spot(_ line: String) -> CGPoint? {
        guard let parts = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [Any], let name = parts.first as? String,
              ["click", "double", "context", "select", "move", "drag", "scroll", "inspect", "hold", "circle", "rect", "line", "arrow", "label", "confirm"]
                .contains(name) else { return nil }
        // The button of a hold and the time of a confirm stand before the point.
        let from = name == "hold" || name == "confirm" ? 2 : 1
        guard parts.count > from + 1, let x = parts[from] as? Double, let y = parts[from + 1] as? Double else { return nil }
        return CGPoint(x: x, y: y)
    }
}

private struct ScreenPicture: View {
    let picture: NSBitmapImageRep
    let spot: CGPoint?

    var body: some View {
        let size = CGSize(width: max(1, picture.pixelsWide), height: max(1, picture.pixelsHigh))
        let image = NSImage(size: size)
        image.addRepresentation(picture)
        return Image(nsImage: image).resizable().aspectRatio(size, contentMode: .fit)
            .overlay {
                GeometryReader { area in
                    if let spot {
                        Circle().fill(Color.accentColor.opacity(0.3)).overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 3))
                            .frame(width: 20, height: 20)
                            .position(x: spot.x / size.width * area.size.width, y: spot.y / size.height * area.size.height)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Bench.line))
            .accessibilityLabel("Picture of the screen")
    }
}
