import AppKit
import SwiftUI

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
