import Darwin
import Foundation

/// A computer with coding agents on it: this Mac, or one that the user's own `ssh` reaches. Both are asked with the
/// same short shell scripts, in which `$codex` and `$claude` are the programs. Nothing is installed on the other one.
struct Computer: Sendable {
    let programs: Programs
    /// What the user types after `ssh`. Nil for this Mac.
    let host: String?
    /// Holds the connections that are kept open, so that only the first command has to sign in.
    let connections: String
    var ssh = URL(fileURLWithPath: "/usr/bin/ssh")

    /// Ends the text a login shell may print before the script runs.
    private static let start = "\u{1E}"

    /// Runs a script to its end. Its arguments are `$1` and on, and reach it exactly as they are.
    func run(_ script: String, _ arguments: [String] = [], seconds: Double) async throws -> Programs.Output {
        let (program, line) = command("printf '\(Self.start)'; \(script)", arguments)
        let answer = try await programs.run(program, line, seconds: seconds)
        guard host == nil || answer.status != 255 else { throw unreachable(answer.error) }
        let output = answer.output.firstIndex(of: Self.start.utf8.first!).map { Data(answer.output[($0 + 1)...]) } ?? Data()
        return Programs.Output(status: answer.status, output: output, error: answer.error)
    }

    /// Starts a script that is talked to while it runs.
    func open(_ script: String, seconds: Int) throws -> ProcessPipe {
        let (program, line) = command(script, [])
        return try ProcessPipe(program, line, environment: programs.environment, seconds: seconds)
    }

    /// Ends the connection that was kept open.
    func close() async {
        guard let host else { return }
        _ = try? await programs.run(ssh, options + ["-O", "exit", "--", host], seconds: 3)
    }

    /// The whole path of a folder the user named.
    func folder(_ path: String) async throws -> String {
        guard path.hasPrefix("/") || path.hasPrefix("~") else { throw AgentFailure("There is no folder at \(path).") }
        let answer = try await run(#"case $1 in "~"*) cd -- "$HOME${1#?}";; *) cd -- "$1";; esac && pwd"#, [path], seconds: 10)
        let folder = answer.text.trimmingCharacters(in: .newlines)
        guard answer.status == 0, !folder.isEmpty else { throw AgentFailure("There is no folder at \(path)\(host.map { " on \($0)" } ?? "").") }
        return folder
    }

    // MARK: Command lines

    private func command(_ script: String, _ arguments: [String]) -> (URL, [String]) {
        guard let host else {
            let names = AgentApp.allCases.map { "\($0.rawValue)=\(Self.quoted(programs.program($0)?.path ?? $0.rawValue)); " }.joined()
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", names + script, "sh"] + arguments)
        }
        // A command over ssh gets a bare PATH. The login shell has the user's own, and the usual places follow it.
        let usual = ["$HOME/.local/bin", "$HOME/.claude/local", "$HOME/.npm-global/bin", "$HOME/.bun/bin", "$HOME/.volta/bin",
                     "$HOME/.local/share/mise/shims", "/opt/homebrew/bin", "/usr/local/bin", "/usr/sbin"].joined(separator: ":")
        let whole = "PATH=\"$PATH:\(usual)\"; export PATH; codex=codex; claude=claude; " + script
        let inner = (["exec", "/bin/sh", "-c", Self.quoted(whole), "sh"] + arguments.map(Self.quoted)).joined(separator: " ")
        return (ssh, options + ["--", host, "exec \"$SHELL\" -lc \(Self.quoted(inner))"])
    }

    /// Never asks for a password, and forwards nothing the user's ssh settings forward.
    private var options: [String] {
        ["-T", "-a", "-x"] + ["BatchMode=yes", "ConnectTimeout=4", "ServerAliveInterval=5", "ServerAliveCountMax=2", "ClearAllForwardings=yes", "RemoteCommand=none",
                              "LogLevel=ERROR", "ControlMaster=auto", "ControlPersist=60", "ControlPath=\(connections)/%C"].flatMap { ["-o", $0] }
    }

    /// For sh, zsh and fish alike: fish also reads a backslash inside single quotes, so it is written outside them.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "\\", with: "\u{0}").replacingOccurrences(of: "'", with: #"'\''"#).replacingOccurrences(of: "\u{0}", with: #"'\\'"#) + "'"
    }

    private func unreachable(_ error: String) -> AgentFailure {
        let host = host ?? "", reason = if error.contains("Host key verification failed") {
            "it is not a known host yet. Run ssh \(host) once in a terminal"
        } else if error.contains("Permission denied") {
            "it did not accept a key. ssh \(host) has to work without a password"
        } else if error.contains("Could not resolve") {
            "there is no computer with this name"
        } else {
            "it may be off or on another network"
        }
        return AgentFailure("\(host) could not be reached: \(reason).")
    }

    /// A new folder that only this user can open. A socket's path must be short, which rules out the usual temporary folder.
    static func connectionsFolder() -> String {
        var name = Array("/tmp/ovc-XXXXXX".utf8CString)
        return mkdtemp(&name).map { String(cString: $0) } ?? FileManager.default.temporaryDirectory.path
    }
}
