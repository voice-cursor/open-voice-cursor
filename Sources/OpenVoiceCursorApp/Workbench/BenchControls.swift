import SwiftUI

struct BenchButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(Bench.body)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Bench.text)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(isEnabled && (isHovering || configuration.isPressed) ? Bench.hover : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Bench.line))
                .contentShape(Rectangle())
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { isHovering = $0 }
        }
    }
}

/// A choice in a row of a few.
struct BenchPill: View {
    let words: String, isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(words)
                .foregroundStyle(isOn ? Bench.onPrimary : Bench.text)
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(isOn ? Bench.primary : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(Bench.line))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(Bench.small).foregroundStyle(Bench.muted)
            TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(Bench.muted)).textFieldStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }
}
