import AppKit
import SwiftUI

struct ToolIcon: View {
    let tool: Tool, side: CGFloat

    var body: some View {
        Group {
            if let picture = NSImage(named: tool.picture) {
                // The artwork leaves a margin around its tile. The outline keeps a black tile visible on a dark page.
                Image(nsImage: picture).resizable().interpolation(.high)
                    .overlay(RoundedRectangle(cornerRadius: side * 0.2, style: .continuous).strokeBorder(Bench.line).padding(side * 0.0625))
            } else {
                Image(systemName: tool.symbol).font(.system(size: side * 0.45)).foregroundStyle(Bench.muted)
                    .frame(width: side, height: side).background(Bench.hover, in: RoundedRectangle(cornerRadius: side * 0.22))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// Every tool as a card.
struct ToolsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tools").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text("What Open Voice Cursor can use besides the screen, the mouse and the keyboard.").foregroundStyle(Bench.muted)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(Tool.all) { tool in ToolCard(tool: tool, state: tool.state(model.preferences)) { place.page = .tool(tool.id) } }
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 40)
            .frame(maxWidth: 784, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ToolCard: View {
    let tool: Tool, state: Tool.State
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ToolIcon(tool: tool, side: 52).saturation(state == .planned ? 0 : 1).opacity(state == .planned ? 0.6 : 1)
                Text(tool.name).font(.system(size: 14, weight: .semibold)).padding(.top, 14)
                Text(tool.summary).foregroundStyle(Bench.muted).padding(.top, 4)
                Spacer(minLength: 16)
                HStack {
                    ToolBadge(state: state)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Bench.muted)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 196, alignment: .topLeading)
            .background(isHovering ? Bench.hover : Bench.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Bench.line))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows what it does and how to set it up.")
    }
}

private struct ToolBadge: View {
    let state: Tool.State

    var body: some View {
        Text(state.rawValue).font(Bench.small).foregroundStyle(state == .on ? Bench.onPrimary : Bench.muted)
            .padding(.horizontal, 10).frame(height: 24)
            .background(state == .on ? Bench.primary : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(Bench.line))
    }
}
