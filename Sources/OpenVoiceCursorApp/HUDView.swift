import SwiftUI

/// Laid out like Skydive: at the right under the menu bar, always in light glass.
struct HUDView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var hud: HUDController
    /// Nil in tests that only draw.
    var panel: HUDPanelController?
    /// Draws the hint as if the pointer were on Viki.
    var showsHint = false

    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    private var shown: VikiPanelState? {
        VikiPanelState.make(hud: model.hud, mode: model.mode, starting: model.starting, talking: model.talking,
                            talkPending: model.talkPending, reconnecting: model.reconnecting, voice: model.voiceActivity,
                            editing: hud.typing, notice: model.notice)
    }

    private var edge: HorizontalAlignment { hud.side == .left ? .leading : hud.side == .right ? .trailing : .center }

    var body: some View {
        VStack(alignment: edge, spacing: 4) {
            if let shown {
                switch shown.form {
                case .voice: voice(shown)
                case .typing: typing(shown)
                }
                if let card = shown.card { AnswerCard(text: card, open: { panel?.showTask() }) }
            }
        }
        .padding(HUDLayout.shadow)
        .fixedSize()
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .contain)
    }

    // MARK: Forms

    private func voice(_ shown: VikiPanelState) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if hud.side == .right { hint("Switch to typing").padding(.top, 14) }
            VStack(spacing: -8) {
                cloud(shown, size: 52, label: "Switch to typing") { panel?.typeTask() }
                    .scaleEffect(1 + min(0.22, model.audioLevel * 0.6))
                    .animation(.easeOut(duration: 0.12), value: model.audioLevel)
                    .gesture(DragGesture(minimumDistance: 4).onEnded { _ in panel?.dropped() })
                    .zIndex(1)
                pill(shown, height: 26) {
                    Text(verbatim: shown.words)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: 170)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            if hud.side == .left { hint("Switch to typing").padding(.top, 14) }
        }
    }

    private func typing(_ shown: VikiPanelState) -> some View {
        VStack(alignment: edge, spacing: 4) {
            HStack(spacing: 8) {
                if shown.takesText, hud.side == .right { hint(toVoice) }
                pill(shown, height: 36) {
                    if shown.takesText {
                        // Still there for its menu, but a press does nothing until something can hear the user.
                        cloud(shown, size: 28, label: toVoice) { if model.canSpeak { panel?.switchInput() } }
                            .grayscale(model.canSpeak ? 0 : 1).opacity(model.canSpeak ? 1 : 0.55)
                        if shown.isEditing { field } else { placeholder(shown.words) }
                    } else {
                        Text(verbatim: shown.words).font(.system(size: 13, weight: .medium))
                    }
                }
                if shown.takesText, hud.side == .left { hint(toVoice) }
            }
            if let task = shown.task {
                Text(verbatim: task)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .frame(maxWidth: 260)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .foregroundStyle(VikiGlass.text)
                    .vikiGlass(in: Capsule())
            }
        }
    }

    // MARK: Parts

    private var toVoice: String { model.canSpeak ? "Switch to voice" : "Set up a voice model in Settings to talk" }

    private func cloud(_ shown: VikiPanelState, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VikiCloudView(mood: shown.mood, size: size)
                .overlay(alignment: .topTrailing) {
                    if model.isRecording {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1))
                            .offset(x: size > 30 ? -4 : 1, y: size > 30 ? 6 : 0)
                            .accessibilityLabel("Recording this session")
                    }
                }
                .scaleEffect(isHovering ? 1.08 : 1)
                .animation(.easeOut(duration: 0.12), value: isHovering)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .overlay { HoverArea { isHovering = $0 } }
        .help(hud.side == .center ? label : "")
        .accessibilityLabel(label)
        .contextMenu { menu }
    }

    /// Says what a click on Viki does, beside it and inside the panel, as the panel is all there is to draw on.
    @ViewBuilder private func hint(_ words: String) -> some View {
        if isHovering || showsHint {
            HStack(spacing: 8) {
                Text(verbatim: words)
                if model.canSpeak || model.talking, let shortcut = Shortcut.effective(model.preferences.shortcuts.switchMode) {
                    Text(verbatim: shortcut.label).foregroundStyle(Color(white: 0.73))
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(VikiGlass.text, in: RoundedRectangle(cornerRadius: 8))
            .fixedSize()
            .accessibilityHidden(true)
        }
    }

    private func pill(_ shown: VikiPanelState, height: CGFloat, @ViewBuilder words: () -> some View) -> some View {
        HStack(spacing: 8) {
            words()
            Button { panel?.stop(shown.stop) } label: {
                Image(systemName: shown.stop == .dismiss ? "xmark" : "stop.fill")
                    .font(.system(size: height > 30 ? 9 : 6, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: height - 12, height: height - 12)
                    .background(VikiGlass.text, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(shown.stop.label)
            .accessibilityLabel(shown.stop.label)
        }
        .foregroundStyle(VikiGlass.text)
        .padding(.leading, height < 30 ? 10 : shown.takesText ? 5 : 14)
        .padding(.trailing, 6)
        .frame(height: height)
        .vikiGlass(in: Capsule())
        .contextMenu { menu }
    }

    private func placeholder(_ words: String) -> some View {
        Button { panel?.typeTask() } label: {
            Text(verbatim: hud.text.isEmpty ? words : hud.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hud.text.isEmpty ? VikiGlass.secondary : VikiGlass.text)
                .lineLimit(1)
                .frame(width: 220, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Type a request")
    }

    private var field: some View {
        TextField("Type a request", text: $hud.text, prompt: Text("Type a request").foregroundStyle(VikiGlass.secondary))
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .focused($isFocused)
            .onSubmit { panel?.submit() }
            .onExitCommand { panel?.cancelTyping() }
            .onAppear { isFocused = true }
            .frame(width: 220)
    }

    @ViewBuilder private var menu: some View {
        if model.hasLive {
            Button(model.talking ? "Turn the Microphone Off" : "Turn the Microphone On") { Task { await model.toggleTalk() } }
                .disabled(!model.canSpeak)
            if model.canContinue { Button("Continue the Task", action: model.continueTask) }
            Divider()
        }
        Button("Open Voice Cursor") { panel?.showHome() }
        Button("Custom Instructions…") { panel?.showSettings(.general) }
        if !model.canSpeak { Button("Set Up Voice…") { panel?.showSettings(.voice) } }
        Button("Settings…") { panel?.showSettings(.general) }
        if model.hasLive {
            Divider()
            Button("End Session", action: model.endSession)
        }
    }
}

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

enum VikiGlass {
    static let text = Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)
    static let secondary = Color(red: 81 / 255, green: 81 / 255, blue: 84 / 255)
}

private extension View {
    func vikiGlass(in shape: some InsettableShape) -> some View {
        background(Color(white: 0.96).opacity(0.67), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.7), lineWidth: 0.85))
            .shadow(color: .black.opacity(0.15), radius: 5, y: 3)
    }
}

/// Tells when the pointer is over a view of a window that is never key, where SwiftUI's own hover does not work.
private struct HoverArea: NSViewRepresentable {
    let changed: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) { view.changed = changed }

    final class TrackingView: NSView {
        var changed: ((Bool) -> Void)?

        // Clicks belong to the button below.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { changed?(false) }
        }
    }
}
