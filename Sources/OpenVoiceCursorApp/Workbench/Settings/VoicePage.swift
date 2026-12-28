import Providers
import SwiftUI

// MARK: Settings

/// The voice model in Settings.
struct VoicePage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voices: VoiceBoard
    @State var open: String?

    private var isOff: Bool { model.preferences.voice?.service == nil }

    var body: some View {
        SettingsCard(title: "Voice model", note: "Turns what you say into words.") {
            ForEach(VoiceService.vendors) { service in
                if service != VoiceService.vendors.first { SettingsLine() }
                vendor(service)
            }
            SettingsLine()
            mac
            if !isOff {
                SettingsLine()
                HStack(spacing: 16) {
                    SettingsText(title: "Only type", help: "Turns every way into voice off")
                    Button("Turn Off Voice") { voices.turnOff() }.buttonStyle(BenchButton())
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
        .task { await voices.look() }
    }

    private func toggle(_ id: String) { open = open == id ? nil : id }

    private func isInUse(_ service: VoiceService) -> Bool { voices.chosen == service && model.canSpeak }

    private func vendor(_ service: VoiceService) -> some View {
        let hasKey = model.hasVoiceKey(service)
        return Disclosure(isOpen: open == service.id, showsArrow: hasKey || open == service.id, toggle: { toggle(service.id) }) {
            VoiceMark(service: service)
            SettingsText(title: service.name, help: voices.chosen == service ? model.preferences.voice?.model ?? service.model : service.model)
            if voices.trying == service.id { StatusWord(words: "Checking…", color: Bench.attention) }
            else if isInUse(service) { StatusWord(words: "In use") }
            else if hasKey { Button("Use") { Task { if await !voices.use(service) { open = service.id } } }.buttonStyle(BenchButton()).disabled(voices.trying != nil) }
            else if open != service.id { Button("Connect") { open = service.id }.buttonStyle(BenchButton()) }
        } details: {
            VoiceKeyForm(service: service, model: model, voices: voices)
            if voices.canForget(service) { Button("Remove Key") { voices.forget(service) }.buttonStyle(BenchButton()) }
            else if hasKey, service.account?.isKnown == true { Text("Its key is the one on the Models page.").foregroundStyle(Bench.muted) }
        }
    }

    private var mac: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VoiceMark(service: .mac)
                SettingsText(title: "This Mac", help: voices.macHears ? "Free, and your voice stays here. One language at a time, and less accurate." : "Needs macOS 26 or later on a Mac with speech recognition")
                if isInUse(.mac) { StatusWord(words: "In use") } else {
                    Button("Use") { Task { await voices.useMac(voices.language) } }.buttonStyle(BenchButton()).disabled(!voices.macHears || voices.trying != nil)
                }
            }
            if voices.macHears, isInUse(.mac) || voices.trying == VoiceService.mac.id || voices.problem?.service == VoiceService.mac.id {
                MacLanguageRow(voices: voices, language: Binding(get: { voices.language }, set: { next in Task { await voices.useMac(next) } })).padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}
