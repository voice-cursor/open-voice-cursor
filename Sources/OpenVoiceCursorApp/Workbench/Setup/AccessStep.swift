import Providers
import SwiftUI

// MARK: Permissions

struct AccessStep: View {
    @ObservedObject var model: AppModel

    private var next: Permission? { Permission.required.first { model.permissions[$0] != true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHead(title: next == nil ? "Everything is allowed" : "Let it see and use this Mac",
                     help: next == nil ? "You can take it back at any time in System Settings." : "Each button opens the right place in System Settings and shows what to do there.")
            VStack(alignment: .leading, spacing: 0) {
                // Who only types is not asked for the microphone.
                ForEach(Permission.allCases.filter { $0 != .microphone || model.canSpeak }) { permission in
                    if permission != .screen { SettingsLine() }
                    row(permission)
                }
            }
            .background(Bench.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Bench.line))
        }
        .padding(.horizontal, 28).padding(.vertical, 22)
        .task {
            // The window may stand beside System Settings while the user turns a switch there.
            while !Task.isCancelled {
                await model.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func row(_ permission: Permission) -> some View {
        HStack(spacing: 14) {
            Image(systemName: permission.symbol).font(.system(size: 15)).frame(width: 32, height: 32)
                .background(Bench.hover, in: RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            SettingsText(title: permission.title, help: permission.purpose)
            if model.permissions[permission] == true {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(Bench.good).accessibilityLabel("Allowed")
            } else if permission == .microphone, model.wasRefused(permission) {
                Button("Open System Settings") { model.openSettings(for: permission) }.buttonStyle(BenchButton())
            } else if permission == next {
                Button("Allow") { ask(permission) }.buttonStyle(BenchMainButton())
            } else {
                Button("Allow") { ask(permission) }.buttonStyle(BenchButton())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private func ask(_ permission: Permission) { Task { await model.check(permission, request: true) } }
}
