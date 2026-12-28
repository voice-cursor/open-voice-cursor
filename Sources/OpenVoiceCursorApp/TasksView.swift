import AppKit
import LiveEngine
import SwiftUI

enum TaskFilter: String, CaseIterable {
    case all = "All", finished = "Finished", asked = "Asked you", stopped = "Stopped", failed = "Failed"

    func takes(_ state: TaskRecord.State) -> Bool {
        switch self {
        case .all: return true
        case .finished: return state == .finished
        case .asked: return state == .asked
        case .stopped: return state == .stopped || state == .paused
        case .failed: return state == .failed
        }
    }
}

extension TaskRecord.State {
    var color: Color {
        switch self {
        case .finished: return Bench.good
        case .working, .asked: return Bench.attention
        case .paused, .stopped: return Bench.muted
        case .failed: return Bench.bad
        }
    }
}

/// Every task, one line each.
struct TasksPage: View {
    @ObservedObject var history: TaskHistory
    @ObservedObject var place: BenchPlace
    var now = Date()

    private struct Day: Identifiable {
        let id: Date, name: String, tasks: [TaskRecord]
    }

    private var days: [Day] {
        let calendar = Calendar.current
        let shown = history.tasks.filter { place.filter.takes($0.state) && $0.matches(place.search) }
        return Dictionary(grouping: shown) { calendar.startOfDay(for: $0.started) }.sorted { $0.key > $1.key }.map { day, tasks in
            Day(id: day, name: Self.name(day, now: now, calendar: calendar), tasks: tasks)
        }
    }

    static func name(_ day: Date, now: Date, calendar: Calendar) -> String {
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        if ago == 0 { return "Today" }
        if ago == 1 { return "Yesterday" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = ago < 7 ? "EEEE" : "d MMMM yyyy"
        return format.string(from: day)
    }

    var body: some View {
        let days = days
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(TaskFilter.allCases, id: \.self) { filter in
                    BenchPill(words: filter.rawValue, isOn: place.filter == filter) { place.filter = filter }
                }
                Spacer()
                SearchField(prompt: "Search words, apps, commands", text: $place.search)
                    .frame(width: 250)
                    .background(Bench.field, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Bench.line))
            }
            .padding(.horizontal, 24)
            .frame(height: 62)
            if days.isEmpty {
                head
                Text(history.tasks.isEmpty ? "Tasks appear here once you start one." : "No task matches.")
                    .foregroundStyle(Bench.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // Inside the list, so a scroll bar that takes room moves the heads with their columns.
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        Section {
                            ForEach(days) { day in
                                Text(day.name).font(Bench.small).foregroundStyle(Bench.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(EdgeInsets(top: 12, leading: 24, bottom: 6, trailing: 24))
                                    .overlay(alignment: .top) { Bench.line.frame(height: 1) }
                                ForEach(day.tasks) { task in
                                    TaskRowButton(task: task) { place.page = .task(task.id) }
                                }
                            }
                        } header: { head.background(Bench.background) }
                    }
                }
                // Another choice of tasks is looked at from its top.
                .id(place.filter.rawValue + place.search)
            }
        }
    }

    private var head: some View {
        TaskRow(dot: .clear, cells: ["Task", "Result", "App", "Requests", "Time"], isHead: true).frame(height: 30)
    }
}

private struct TaskRowButton: View {
    let task: TaskRecord
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            TaskRow(dot: task.state.color,
                    cells: [task.said, task.state.title, task.app, task.requests.isEmpty ? "" : "\(task.requests.count)",
                            task.started.formatted(date: .omitted, time: .shortened)])
                .frame(height: 38)
                .background(isHovering ? Bench.hover : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

private struct TaskRow: View {
    let dot: Color
    let cells: [String]
    var isHead = false

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(verbatim: cells[0]).foregroundStyle(isHead ? Bench.muted : Bench.text).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: cells[1]).frame(width: 90, alignment: .leading)
            Text(verbatim: cells[2]).frame(width: 110, alignment: .leading)
            Text(verbatim: cells[3]).frame(width: 60, alignment: .leading)
            Text(verbatim: cells[4]).frame(width: 66, alignment: .trailing)
        }
        .font(isHead ? Bench.small : Bench.body)
        .foregroundStyle(Bench.muted)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
    }
}

// MARK: One task

/// What the model was told and what it sent back.
struct TaskPage: View {
    @ObservedObject var history: TaskHistory
    @ObservedObject var place: BenchPlace
    let id: String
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
                Text(verbatim: [task.state.title, task.seconds.map(Self.seconds), task.started.formatted(date: .omitted, time: .shortened)]
                    .compactMap { $0 }.joined(separator: " · ")).font(Bench.small).foregroundStyle(Bench.muted).fixedSize()
                Spacer(minLength: 0)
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

    static func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }

    // MARK: Commands

    @ViewBuilder private func commands(_ task: TaskRecord) -> some View {
        if let note = task.note, !note.isEmpty {
            Text(verbatim: note).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(task.requests.enumerated()), id: \.offset) { index, item in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Request \(index + 1)").font(Bench.strong)
                    if let first = item.first { Text("first command after \(Self.seconds(first))").font(Bench.small).foregroundStyle(Bench.muted) }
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
            text("Instructions", "the same for every request", EngineSession.instructions)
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
        var facts: [(String, String)] = line.map { [("Command", $0.line), ("Sent at", Self.seconds($0.at))] } ?? [("Model", shown.model), ("Thinking effort", shown.effort)]
        if let receipt = line?.receipt, !receipt.isEmpty { facts.append(("Told the model", receipt)) }
        if !shown.app.isEmpty { facts.append(("In front", shown.app)) }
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
