import AppKit
import Carbon.HIToolbox
import Providers

/// What this Mac says about the user's speech: the languages they use and the names of the apps that are open. It goes
/// to the transcription service when the microphone opens, and is never written to a
/// file.
enum SpeechHints {
    static let maxLanguages = 5, maxKeywords = 50
    /// In characters. OpenAI documents no size limit for keywords, only that a session update it finds invalid is refused,
    /// which would cost all the hints. These are our own modest bounds: far more than app names need.
    static let maxKeywordLength = 50, maxKeywordsLength = 1000

    /// The languages are read now, as macOS answers about keyboards only on the main thread; the apps with each hold and when
    /// hands-free is turned on.
    @MainActor static func options() -> VoiceOptions {
        var options = VoiceOptions()
        options.languages = languages(preferred: Locale.preferredLanguages, keyboards: keyboardLanguages())
        options.keywords = { keywords(openApps()) }
        return options
    }

    /// For a live session, also as a sentence for the recognizers that read one before the sound.
    @MainActor static func recognizer() -> RecognizerHints {
        let apps = openApps()
        return RecognizerHints(languages: languages(preferred: Locale.preferredLanguages, keyboards: keyboardLanguages()), names: keywords(apps),
                               prompt: prompt(languages: languageNames(), apps: apps))
    }

    /// The one of these languages this user most likely speaks.
    @MainActor static func likely(of offered: [String]) -> String? {
        for wanted in Locale.preferredLanguages + keyboardLanguages() {
            let wanted = Locale.Language(identifier: wanted)
            let same = offered.filter { Locale.Language(identifier: $0).languageCode == wanted.languageCode }
            // The region first, then the way it is written: a Mac in Simplified Chinese can stand in any country.
            if let found = same.first(where: { Locale.Language(identifier: $0).region == wanted.region })
                ?? same.first(where: { Locale.Language(identifier: $0).maximalIdentifier.contains(wanted.script?.identifier ?? "") }) ?? same.first { return found }
        }
        return offered.first { $0 == "en-US" } ?? offered.first
    }

    static func prompt(languages: [String], apps: [String]) -> String? {
        var words: [String] = []
        if !languages.isEmpty { words.append("The speaker uses " + languages.joined(separator: " and ") + ".") }
        if !apps.isEmpty { words.append("Apps open on their computer: " + apps.prefix(40).joined(separator: ", ") + ".") }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// In English, as the model and the recognizer are told.
    @MainActor static func languageNames() -> [String] {
        let english = Locale(identifier: "en")
        return languages(preferred: Locale.preferredLanguages, keyboards: keyboardLanguages())
            .compactMap { english.localizedString(forLanguageCode: $0) }
    }

    /// Only two-letter codes. One code the service does not know costs all the hints, and it knows few of the longer ones,
    /// which macOS also gives for a language that has no short one.
    static func languages(preferred: [String], keyboards: [String]) -> [String] {
        let codes = (preferred + keyboards).compactMap { Locale.Language(identifier: $0).languageCode?.identifier(.alpha2) }
            .filter { $0.count == 2 }
        return unique(codes, atMost: maxLanguages)
    }

    /// A name that is too long is left out, as half a name is no hint.
    static func keywords(_ names: [String]) -> [String] {
        let usable = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= maxKeywordLength }
        var room = maxKeywordsLength
        return unique(usable, atMost: maxKeywords).filter { name in
            guard name.count <= room else { return false }
            room -= name.count
            return true
        }
    }

    private static func unique(_ values: [String], atMost limit: Int) -> [String] {
        var seen: Set<String> = []
        return Array(values.filter { seen.insert($0).inserted }.prefix(limit))
    }

    /// Apps with a Dock icon. Safe on any thread.
    private static func openApps() -> [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
    }

    /// The first language of each enabled keyboard is the one it is meant for; the rest it can merely type.
    @MainActor private static func keyboardLanguages() -> [String] {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource] as CFDictionary
        let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return sources.compactMap { source in
            guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
            return (Unmanaged<CFArray>.fromOpaque(value).takeUnretainedValue() as? [String])?.first
        }
    }
}
