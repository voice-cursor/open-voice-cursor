import SwiftUI

// MARK: Home

/// Two ways to start, and nothing else to look at.
struct HomePage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var place: BenchPlace
    let actions: Workbench.Actions

    private var canSend: Bool { !model.opening && !place.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Only a voice model is missing. While more is, the button stays on and leads to the setup.
    private var isMute: Bool { !model.canSpeak && model.setupNeeded == nil }

    var body: some View {
        VStack(spacing: 22) {
            VikiCloudView(mood: .resting, size: 76)
            Text("What should I do on this Mac?").font(.system(size: 22, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if model.hasLive { running } else {
                VoiceButton(words: model.opening ? (model.vision == .checking || model.isCheckingKey ? "Checking your key…" : "Starting…") : "Tap to start with voice", isOff: isMute,
                            action: actions.voice)
                    .disabled(model.opening || isMute)
                    .help(isMute ? AppModel.needsVoice : "")
                if isMute {
                    HStack(spacing: 6) {
                        Text("Set up a voice model to talk.").foregroundStyle(Bench.muted)
                        Button("Set Up Voice") { place.show(.voice) }.buttonStyle(.link)
                    }
                    .padding(.vertical, -10)
                }
                Text("or").font(Bench.small).foregroundStyle(Bench.muted).padding(.vertical, -6)
            }
            request
            if let notice = model.notice { news(notice) }
            hints
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var request: some View {
        HStack(spacing: 10) {
            TextField("Request", text: $place.draft, prompt: Text("Type your request to start").foregroundStyle(Bench.muted))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canSend ? Bench.onPrimary : Bench.muted)
                    .frame(width: 28, height: 28)
                    .background(canSend ? Bench.primary : Bench.hover, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(height: 48)
        .background(Bench.field, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Bench.line))
    }

    private func send() { if canSend { actions.send(place.draft) } }

    /// The one row about now, only while a session is open.
    private var running: some View {
        Button(action: actions.resume) {
            HStack(spacing: 10) {
                Circle().fill(model.hud.isActive ? Bench.attention : Bench.good).frame(width: 7, height: 7)
                Text(model.history.tasks.first { $0.state == .working }?.said ?? (model.talking ? "Voice is on" : "Typing is on")).lineLimit(1)
                Spacer()
                Text(model.canStop && model.hud.isActive ? "Working" : "Show Viki").foregroundStyle(Bench.muted)
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Bench.muted)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Bench.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Hides this window and goes back to the session.")
    }

    private var hints: some View {
        HStack(spacing: 22) {
            if let shortcut = Shortcut.effective(model.preferences.shortcuts.switchMode) { hint(shortcut.label, model.canSpeak ? "Voice or typing" : "Start typing") }
            hint("Esc", "Pause")
        }
    }

    private func hint(_ key: String, _ words: String) -> some View {
        HStack(spacing: 7) {
            Text(key).font(.system(size: 11)).padding(.horizontal, 6).frame(height: 18)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Bench.line))
            Text(words).font(Bench.small)
        }
        .foregroundStyle(Bench.muted)
        .fixedSize()
    }

    private func news(_ words: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle").foregroundStyle(Bench.attention)
            Text(words).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switch model.missing {
            case .model: Button("Open Settings") { place.show(.models) }.buttonStyle(BenchButton())
            case .voice: Button("Open Settings") { place.show(.voice) }.buttonStyle(BenchButton())
            case .access: Button("Open Settings") { place.show(.permissions) }.buttonStyle(BenchButton())
            case nil: Button("Dismiss", action: model.dismissNotice).buttonStyle(BenchButton())
            }
        }
        .font(Bench.small)
    }
}

private struct VoiceButton: View {
    let words: String
    /// There is nothing to hear the user, so it is gray. While a session opens it only fades.
    var isOff = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isOff ? "mic.slash" : "mic").font(.system(size: 15, weight: .medium)).foregroundStyle(isOff ? Bench.muted : Bench.primary)
                    .frame(width: 32, height: 32).background(isOff ? Bench.background : Bench.onPrimary, in: Circle())
                Text(words).font(.system(size: 15, weight: .semibold)).foregroundStyle(isOff ? Bench.muted : Bench.onPrimary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 22)
            .frame(height: 48)
            .background(isOff ? Bench.hover : Bench.primary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isOff ? 1 : !isEnabled ? 0.6 : isHovering ? 0.9 : 1)
        .onHover { isHovering = $0 }
    }
}
