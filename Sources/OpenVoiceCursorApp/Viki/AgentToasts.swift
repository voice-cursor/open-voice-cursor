import AppKit
import CodingAgents
import SwiftUI

/// News of the coding agents, under Viki or alone in its place. Several lie on each other until the pointer is on them.
struct AgentToasts: View {
    @ObservedObject var reminders: AgentReminders
    /// Shows the session, or the list of all without one.
    var open: (String?) -> Void = { _ in }
    /// Shows it in its own app.
    var show: (String) -> Void = { _ in }
    /// Draws them as if the pointer were there.
    var isOpened = false
    @State private var isHovering = false

    private static let most = 4

    var body: some View {
        let toasts = reminders.toasts, isSpread = isHovering || isOpened
        VStack(spacing: 6) {
            if !toasts.isEmpty {
                ToastPile(isSpread: isSpread) {
                    ForEach(Array(toasts.prefix(Self.most).enumerated()), id: \.element.id) { index, toast in
                        card(toast, depth: isSpread ? 0 : index, more: isSpread || index > 0 ? 0 : toasts.count - 1)
                            .zIndex(-Double(index))
                            // On its way out it fades by itself, before the window closes around the rest.
                            .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94, anchor: .top)).combined(with: .offset(y: -8)), removal: .identity))
                    }
                }
                if isSpread, toasts.count > Self.most {
                    Button { open(nil) } label: {
                        Text("\(toasts.count - Self.most) more").font(.system(size: 11, weight: .medium)).foregroundStyle(VikiGlass.secondary)
                            .padding(.horizontal, 12).frame(height: 24).vikiGlass(in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: toasts.isEmpty ? 0 : HUDLayout.cardWidth)
        .overlay { if !toasts.isEmpty { HoverArea { isHovering = $0; reminders.isHeld = $0 } } }
        .animation(.spring(duration: 0.3, bounce: 0.15), value: isSpread)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: toasts.map(\.id))
    }

    private func card(_ toast: AgentReminders.Toast, depth: Int, more: Int) -> some View {
        AgentToastCard(toast: toast, depth: depth, more: more, hasClose: isHovering || isOpened, open: { open(toast.id); reminders.dismiss(toast.id) },
                       show: { show(toast.id); reminders.dismiss(toast.id) }, close: { reminders.dismiss(toast.id) })
            .contextMenu {
                Button("Dismiss All") { reminders.dismissAll() }
                Button("Show Agents") { open(nil) }
            }
    }
}

private struct AgentToastCard: View {
    let toast: AgentReminders.Toast
    /// Its place in the pile, from the top. Only the first one can be read.
    let depth: Int
    /// How many lie under it.
    let more: Int
    let hasClose: Bool
    let open: () -> Void, show: () -> Void, close: () -> Void
    private static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    private var isShown: Bool { !toast.isLeaving }

    var body: some View {
        HStack(spacing: 11) {
            Button(action: open) {
                HStack(spacing: 11) {
                    AgentTile(app: toast.app, kind: toast.kind)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: toast.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(VikiGlass.text)
                        Text(verbatim: toast.detail).font(.system(size: 11.5)).foregroundStyle(VikiGlass.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(toast.app.name), \(toast.title), \(toast.kind == .needsUser ? "" : toast.kind == .failed ? "failed, " : "finished, ")\(toast.detail)")
            .accessibilityHint("Opens the session.")
            if more > 0 {
                Text("+\(more)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(VikiGlass.secondary)
            } else if toast.kind == .needsUser {
                Button(action: toast.opensIn == nil ? open : show) {
                    Text("Open").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 11).frame(height: 24).background(VikiGlass.text, in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(toast.opensIn.map { "Open in \($0)" } ?? "Open the session")
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 13)
        .opacity(depth == 0 ? 1 : 0)
        .frame(height: ToastPile.height)
        // Nothing shines through from below.
        .background(more > 0 || depth > 0 ? Color(white: 0.95 - 0.04 * Double(min(depth, 2))) : .clear, in: Self.shape)
        .vikiGlass(in: Self.shape)
        .overlay(alignment: .topLeading) {
            if hasClose, depth == 0 {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(VikiGlass.text)
                        .frame(width: 18, height: 18).background(Color(white: 0.98), in: Circle())
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
                .offset(x: -5, y: -5)
            }
        }
        .scaleEffect(1 - 0.06 * CGFloat(min(depth, 2)), anchor: .bottom)
        .allowsHitTesting(depth == 0)
        .accessibilityHidden(depth > 0)
        .opacity(isShown && depth < 3 ? 1 : 0)
        .scaleEffect(isShown ? 1 : 0.94, anchor: .top)
        .animation(.easeIn(duration: 0.18), value: toast.isLeaving)
    }
}

/// One under the other, or each a little lower than the one that lies on it.
private struct ToastPile: Layout {
    static let height: CGFloat = 58
    let isSpread: Bool

    private func top(_ index: Int) -> CGFloat { isSpread ? CGFloat(index) * (Self.height + 6) : CGFloat(min(index, 2)) * 6 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? HUDLayout.cardWidth, height: top(max(subviews.count - 1, 0)) + Self.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + top(index)), proposal: ProposedViewSize(width: bounds.width, height: Self.height))
        }
    }
}

/// The agent's mark, with what happened at its corner.
private struct AgentTile: View {
    let app: AgentApp, kind: AgentReminders.Toast.Kind

    var body: some View {
        mark
            .frame(width: 36, height: 36)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: badge.symbol)
                    .font(.system(size: 8, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 15, height: 15).background(badge.color, in: Circle())
                    .overlay(Circle().strokeBorder(Color(white: 0.96), lineWidth: 1.5).padding(-1.5))
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)
    }

    private var badge: (symbol: String, color: Color) {
        switch kind {
        case .finished: ("checkmark", Color(red: 0.16, green: 0.67, blue: 0.36))
        case .failed: ("xmark", Color(red: 0.87, green: 0.25, blue: 0.22))
        case .needsUser: ("exclamationmark", Color(red: 0.95, green: 0.56, blue: 0.08))
        }
    }

    @ViewBuilder private var mark: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        if app == .orca, let icon = Self.orca {
            Image(nsImage: icon).resizable().scaledToFit().padding(-2)
        } else {
            let color = app == .claude ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color(white: 0.09)
            shape.fill(LinearGradient(colors: [color.opacity(0.86), color], startPoint: .top, endPoint: .bottom)).overlay {
                if let image = ServiceMark.images[app == .claude ? "anthropic" : app == .codex ? "openai" : ""] {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 20, height: 20)
                } else { Image(systemName: "terminal").font(.system(size: 15, weight: .medium)) }
            }
            .foregroundStyle(.white)
        }
    }

    private static let orca = AgentApp.orca.installed.map { NSWorkspace.shared.icon(forFile: $0.path) }
}
