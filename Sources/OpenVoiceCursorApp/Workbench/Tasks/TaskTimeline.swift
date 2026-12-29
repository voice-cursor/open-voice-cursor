import SwiftUI

/// Where the time of a task went, as one bar. A press on a part opens its request.
struct TaskTimeline: View {
    let task: TaskRecord
    let chosen: Int
    let choose: (Int) -> Void

    var body: some View {
        let spans = task.spans
        let start = min(0, spans.map(\.from).min() ?? 0), end = max(task.seconds ?? 0, spans.map(\.to).max() ?? 0)
        if !spans.isEmpty, end > start {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { area in
                    let scale = area.size.width / (end - start)
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5).fill(Bench.hover)
                        ForEach(spans.indices, id: \.self) { index in
                            let span = spans[index]
                            Button { choose(span.request) } label: {
                                Self.color(span.kind).opacity(span.request == chosen ? 1 : 0.55)
                                    // A short one can still be seen.
                                    .frame(width: max(2, (span.to - span.from) * scale)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: (span.from - start) * scale)
                            .help(Self.words(span))
                            .accessibilityLabel(Self.words(span))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .frame(height: 16)
                HStack(spacing: 16) {
                    legend(.thinking, "Thinking")
                    legend(.acting, "Acting")
                    Spacer()
                    Text(TaskPage.seconds(end - start)).foregroundStyle(Bench.muted)
                }
                .font(Bench.small)
            }
        }
    }

    @ViewBuilder private func legend(_ kind: TaskRecord.Span.Kind, _ name: String) -> some View {
        let time = task.time(kind)
        if time > 0 {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Self.color(kind)).frame(width: 9, height: 9)
                Text("\(name) \(TaskPage.seconds(time))").foregroundStyle(Bench.muted)
            }
        }
    }

    private static func color(_ kind: TaskRecord.Span.Kind) -> Color { kind == .thinking ? Bench.attention : Bench.good }

    static func words(_ span: TaskRecord.Span) -> String {
        "Request \(span.request + 1): \(span.kind == .thinking ? "thinking" : "acting") for \(TaskPage.seconds(span.to - span.from))"
    }
}
