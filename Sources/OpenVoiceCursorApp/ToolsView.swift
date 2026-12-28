import AppKit
import SwiftUI

/// Something Open Voice Cursor can use besides the screen, the mouse and the keyboard.
struct Tool: Identifiable, Equatable {
    struct Fact: Equatable { let name: String, value: String }
    struct Point: Equatable { let symbol: String, title: String, words: String }

    let id: String
    let name: String
    let summary: String
    /// Name of the picture in the app, and the symbol that stands in when there is none.
    let picture: String, symbol: String
    let facts: [Fact]
    let about: String
    let abilities: [Point]
    let steps: [String]
    let access: String
    /// Where it is installed from. Nil while Open Voice Cursor cannot use it yet.
    let store: URL?

    static let all = [chrome]

    static let chrome = Tool(
        id: "chrome", name: "VoiceCursor Chrome Extension", summary: "Reads and works in Chrome pages directly.",
        picture: "ChromeExtension", symbol: "globe",
        facts: [Fact(name: "Works with", value: "Google Chrome"), Fact(name: "Made by", value: "VoiceCursor"),
                Fact(name: "Category", value: "Browser"), Fact(name: "Installs from", value: "Chrome Web Store")],
        about: """
            Open Voice Cursor sees a web page the way you do, as a picture, and works in it with the mouse and the keyboard. \
            With the extension it can also read the page as text and use its links, buttons and fields directly, which helps \
            with long pages, small text and forms.
            """,
        abilities: [
            Point(symbol: "text.alignleft", title: "Read the page", words: "The whole page as exact text with its links, not only the part on the screen."),
            Point(symbol: "cursorarrow.click", title: "Click by element", words: "Presses the link or button itself, not a spot on the screen."),
            Point(symbol: "character.cursor.ibeam", title: "Fill in forms", words: "Puts text straight into the field it belongs to."),
        ],
        steps: ["Press Install. The Chrome Web Store opens in Chrome.",
                "Press Add to Chrome, and confirm.",
                "Come back here. The button changes once the extension is connected.",
                "Ask for something on a page, such as “Sum up this article”."],
        access: "Chrome will ask you to let the extension read and change pages on all websites. You can turn it off or remove it in Chrome at any time.",
        store: nil)
}

private struct ToolIcon: View {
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
    @ObservedObject var place: BenchPlace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tools").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text("What Open Voice Cursor can use besides the screen, the mouse and the keyboard.").foregroundStyle(Bench.muted)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(Tool.all) { tool in ToolCard(tool: tool) { place.page = .tool(tool.id) } }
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
    let tool: Tool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ToolIcon(tool: tool, side: 52).saturation(tool.store == nil ? 0 : 1).opacity(tool.store == nil ? 0.6 : 1)
                Text(tool.name).font(.system(size: 14, weight: .semibold)).padding(.top, 14)
                Text(tool.summary).foregroundStyle(Bench.muted).padding(.top, 4)
                Spacer(minLength: 16)
                HStack {
                    ToolState(tool: tool)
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
        .accessibilityHint("Shows what it does and how to install it.")
    }
}

private struct ToolState: View {
    let tool: Tool

    var body: some View {
        Text(tool.store == nil ? "Coming soon" : "Available").font(Bench.small).foregroundStyle(Bench.muted)
            .padding(.horizontal, 10).frame(height: 24).overlay(Capsule().strokeBorder(Bench.line))
    }
}

/// One tool: what it is, what it adds, how to install it.
struct ToolPage: View {
    let tool: Tool
    @ObservedObject var place: BenchPlace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Button { place.page = .tools } label: { Label("Tools", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(Bench.muted)
                    .accessibilityLabel("Back to Tools")
                header
                facts
                section("About") { Text(tool.about).lineSpacing(3) }
                section("What it adds") { abilities }
                section("How to set it up") { steps }
                section("What it can access") { Text(tool.access).lineSpacing(3) }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: 784, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        HStack(spacing: 20) {
            ToolIcon(tool: tool, side: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(tool.name).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(tool.summary).font(.system(size: 14)).foregroundStyle(Bench.muted)
            }
            Spacer(minLength: 12)
            VStack(spacing: 6) {
                Button { if let store = tool.store { NSWorkspace.shared.open(store) } } label: {
                    Text("Install").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tool.store == nil ? Bench.muted : Bench.onPrimary)
                        .frame(width: 104, height: 34)
                        .background(tool.store == nil ? Bench.hover : Bench.primary, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(tool.store == nil)
                if tool.store == nil { Text("Coming soon").font(Bench.small).foregroundStyle(Bench.muted) }
            }
        }
    }

    private var facts: some View {
        HStack(spacing: 0) {
            ForEach(Array(tool.facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 { Bench.line.frame(width: 1, height: 30) }
                VStack(spacing: 4) {
                    Text(fact.name).font(Bench.small).foregroundStyle(Bench.muted)
                    Text(fact.value).font(Bench.strong)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Bench.line.frame(height: 1) }
        .overlay(alignment: .bottom) { Bench.line.frame(height: 1) }
    }

    private var abilities: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(tool.abilities, id: \.title) { point in
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: point.symbol).font(.system(size: 17)).frame(height: 24)
                    Text(point.title).font(Bench.strong)
                    Text(point.words).foregroundStyle(Bench.muted)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(tool.steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 12) {
                    Text("\(index + 1)").font(Bench.small.weight(.semibold))
                        .frame(width: 24, height: 24).background(Bench.hover, in: Circle())
                    Text(step)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
