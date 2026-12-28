import SwiftUI

/// Rows that belong together, with a line between them.
struct SettingsCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(Bench.strong).accessibilityAddTraits(.isHeader)
                    if let note { Text(note).font(Bench.small).foregroundStyle(Bench.muted) }
                }
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        }
    }
}

/// The line between two rows of a card.
struct SettingsLine: View {
    var body: some View { Bench.line.frame(height: 1) }
}

struct SettingsText: View {
    let title: String
    var help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 14))
            if let help { Text(help).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A dot and a word about how something stands.
struct StatusWord: View {
    let words: String
    var color = Bench.good

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(words).foregroundStyle(Bench.muted).lineLimit(1)
        }
        .fixedSize()
    }
}

/// One choice out of a few, all in view. Rare ones stand behind More.
struct BenchSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var more: [(Value, String)] = []

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { option in
                Button { selection = option.0 } label: { face(option.1, isOn: selection == option.0) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == option.0 ? .isSelected : [])
            }
            if !more.isEmpty {
                let chosen = more.first { $0.0 == selection }
                Menu { ForEach(more, id: \.0) { option in Button(option.1) { selection = option.0 } } } label: {
                    face(chosen?.1 ?? "More…", isOn: chosen != nil)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            }
        }
        .padding(2)
        .background(Bench.field, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Bench.line))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func face(_ words: String, isOn: Bool) -> some View {
        Text(words).foregroundStyle(isOn ? Bench.text : Bench.muted)
            .padding(.horizontal, 11).frame(height: 24)
            .background(isOn ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

/// The one button a row is there for.
struct BenchMainButton: ButtonStyle {
    var height: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Bench.body).lineLimit(1).fixedSize()
            .foregroundStyle(Bench.onPrimary)
            .padding(.horizontal, height > 28 ? 16 : 11).frame(height: height)
            .background(Bench.primary, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.8 : 1)
    }
}

struct BenchField: ViewModifier {
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 30)
            .background(Bench.field, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Bench.line))
    }
}

struct ProblemText: View {
    let words: String
    var body: some View { Text(words).foregroundStyle(Bench.bad).fixedSize(horizontal: false, vertical: true) }
}

/// The example shown in an empty field.
func mutedText(_ words: String) -> Text { Text(verbatim: words).foregroundStyle(Bench.muted) }
