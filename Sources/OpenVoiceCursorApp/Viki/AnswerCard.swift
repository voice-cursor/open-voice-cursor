import SwiftUI

/// What Viki answers, asks or could not do. A click opens the task, where a long answer stands in full.
struct AnswerCard: View {
    let text: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            NaturalWidth(limit: HUDLayout.cardWidth) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        VikiCloudView(mood: .listening, size: 16, tilts: false)
                        Text("Viki").font(.system(size: 11, weight: .medium)).foregroundStyle(VikiGlass.secondary)
                    }
                    Text(verbatim: text)
                        .font(.system(size: 12))
                        .lineSpacing(1.5)
                        .foregroundStyle(VikiGlass.text)
                        .multilineTextAlignment(.leading)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .vikiGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
        }
        .accessibilityLabel(text)
        .accessibilityHint("Opens the task.")
    }
}

/// As wide as the content wants to be, up to a limit where it wraps.
private struct NaturalWidth: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        return content.sizeThatFits(.init(width: min(content.sizeThatFits(.unspecified).width, limit), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: nil))
    }
}
