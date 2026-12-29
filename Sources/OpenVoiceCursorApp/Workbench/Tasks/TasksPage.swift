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

extension TaskRecord {
    /// What it cost, or the tokens it used where there is no price.
    var cost: String { spent?.amount(isOver: state != .working) ?? "" }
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
        TaskRow(dot: .clear, cells: ["Task", "Result", "App", "Requests", "Cost", "Time"], isHead: true).frame(height: 30)
    }
}

private struct TaskRowButton: View {
    let task: TaskRecord
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            TaskRow(dot: task.state.color,
                    note: task.state == .failed ? task.note : nil,
                    cells: [task.said, task.state.title, task.app, task.requests.isEmpty ? "" : "\(task.requests.count)", task.cost,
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
    /// Why it failed.
    var note: String?
    let cells: [String]
    var isHead = false

    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(dot).frame(width: 7, height: 7)
            HStack(spacing: 10) {
                Text(verbatim: cells[0]).foregroundStyle(isHead ? Bench.muted : Bench.text).layoutPriority(1)
                if let note { Text(verbatim: note).font(Bench.small) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: cells[1]).frame(width: 90, alignment: .leading)
            Text(verbatim: cells[2]).frame(width: 110, alignment: .leading)
            Text(verbatim: cells[3]).frame(width: 60, alignment: .leading)
            Text(verbatim: cells[4]).frame(width: 96, alignment: .leading)
            Text(verbatim: cells[5]).frame(width: 66, alignment: .trailing)
        }
        .font(isHead ? Bench.small : Bench.body)
        .foregroundStyle(Bench.muted)
        .lineLimit(1)
        .padding(.horizontal, 24)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
    }
}
