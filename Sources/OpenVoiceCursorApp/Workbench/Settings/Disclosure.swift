import SwiftUI

/// A row that opens to show more. The whole row can be pressed.
struct Disclosure<Head: View, Details: View>: View {
    let isOpen: Bool
    /// A row with its own button to open it needs no arrow.
    var showsArrow = true
    let toggle: () -> Void
    @ViewBuilder let head: Head
    @ViewBuilder let details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                head
                if showsArrow {
                    Button(action: toggle) {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(Bench.muted)
                            .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 16, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isOpen ? "Hide details" : "Show details")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { details }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(EdgeInsets(top: 2, leading: 54, bottom: 16, trailing: 14))
            }
        }
    }
}
