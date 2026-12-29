import AppKit
import SwiftUI

/// One tool: what it is, what it adds, how to set it up.
struct ToolPage: View {
    let tool: Tool
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Button { place.page = .tools } label: { Label("Tools", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(Bench.muted)
                    .accessibilityLabel("Back to Tools")
                header
                facts
                if tool.id == Tool.agents.id { Button("Show the Sessions") { place.page = .agents }.buttonStyle(BenchMainButton()) }
                about
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .frame(maxWidth: 784, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private var about: some View {
        section("About") { Text(tool.about).lineSpacing(3) }
        section("What it adds") { abilities }
        section("How to set it up") { steps }
        section("What it can access") { Text(tool.access).lineSpacing(3) }
    }

    private var header: some View {
        HStack(spacing: 20) {
            ToolIcon(tool: tool, side: 96)
            VStack(alignment: .leading, spacing: 5) {
                Text(tool.name).font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(tool.summary).font(.system(size: 14)).foregroundStyle(Bench.muted)
            }
            Spacer(minLength: 12)
            VStack(spacing: 6) { action }
        }
    }

    @ViewBuilder private var action: some View {
        switch tool.source {
        case .builtIn(let setting):
            Toggle(tool.name, isOn: Binding(get: { model.preferences[keyPath: setting] }, set: { isOn in model.change { $0[keyPath: setting] = isOn } }))
                .labelsHidden().toggleStyle(.switch).controlSize(.large)
        case .store(let page):
            button("Install", isFilled: page != nil) { if let page { NSWorkspace.shared.open(page) } }.disabled(page == nil)
            if page == nil { Text("Coming soon").font(Bench.small).foregroundStyle(Bench.muted) }
        }
    }

    private func button(_ words: String, isFilled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isFilled ? Bench.onPrimary : Bench.muted)
                .frame(width: 104, height: 34)
                .background(isFilled ? Bench.primary : Bench.hover, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
