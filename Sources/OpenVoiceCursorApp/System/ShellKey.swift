import Foundation

/// Asks the user's login shell for `OPENAI_API_KEY`, once, when no key is known. The key is offered, never taken by itself,
/// and never logged.
enum ShellKey {
    static func find(shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
                     limit: TimeInterval = 5) async -> String? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async { done.resume(returning: ask(shell, limit)) }
        }
    }

    private static func ask(_ shell: String, _ limit: TimeInterval) -> String? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        // Profiles can print words of their own, so the value stands between two marks.
        process.arguments = ["-ilc", "printf '<key>%s</key>' \"$\(ProviderDraft.environmentName)\""]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // An interactive shell ignores a polite request to end.
        let end = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: end)
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        end.cancel()
        return key(in: String(decoding: bytes, as: UTF8.self))
    }

    static func key(in text: String) -> String? {
        guard let start = text.range(of: "<key>"), let end = text.range(of: "</key>", range: start.upperBound..<text.endIndex) else { return nil }
        let key = text[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return key.hasPrefix("sk-") && key.count < 512 ? key : nil
    }
}
