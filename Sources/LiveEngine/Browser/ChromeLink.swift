import AppKit
import Foundation

/// The connection to the VoiceCursor Chrome extension, which Open Voice Cursor shares with VoiceCursor.
///
/// Chrome starts the extension's native messaging host, a one-line script that relays stdio to a Unix
/// socket here; Chrome lets only the extensions in the host's manifest start it, and the socket accepts
/// only that relay when Google-signed Chrome is its parent. Messages are Chrome's native messaging frames:
/// requests `{id, method, params}`, answers `{id, result}` or `{id, error}`. The extension's own ids are
/// strings, ours are numbers. The protocol is VoiceCursor's (`Docs/Tech_Design/chrome-browser-control.md`
/// in its repository), version 5.
///
/// So far the engine only reads the state of the tab in front: whether it is loading and its address. That
/// stays on this Mac; nothing of it reaches the model.
@MainActor
public final class ChromeLink {
    public static let shared = ChromeLink()

    nonisolated static let hostName = "com.signalratio.voicecursor.browser"
    nonisolated static let extensionIDs = ["gmbmppbijebefmjhdfpdeknkhjlpomej", "aoibldkbccndfgfnfhhaooknoilcpbfl"]
    nonisolated static let protocolVersion = 5
    nonisolated static let chromeBundleID = "com.google.Chrome"

    struct Failure: Error, Equatable {
        let code: String
        let message: String
    }

    /// The tab in front of the user in the window they used last.
    struct FrontTab: Equatable {
        let url: String
        let loading: Bool
    }

    private var listener: ChromeSocket.Listener?
    private var connection: ChromeSocket.Connection?
    /// Connections that have not said hello yet. Only this keeps them alive until then.
    private var greeting: [ChromeSocket.Connection] = []
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var nextID = 1

    public var isConnected: Bool { connection != nil }

    /// Listens for the extension. The host is installed only where no other app has installed it: when
    /// VoiceCursor is on this Mac, the extension stays with VoiceCursor.
    public func start() {
        guard listener == nil else { return }
        do {
            let socket = Self.supportURL.appending(path: "bridge.sock").path
            try Self.installHost(socketPath: socket)
            listener = try ChromeSocket.Listener(path: socket) { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
        } catch {
            EngineLog.log.error("chrome link did not start: \(String(describing: error), privacy: .public)")
        }
    }

    /// Whether Chrome is the app in front and the extension answers there.
    var isInFront: Bool {
        isConnected && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.chromeBundleID
    }

    func frontTab() async throws -> FrontTab? {
        let tabs = try await request("tabs.user", timeout: .milliseconds(500))["tabs"] as? [[String: Any]] ?? []
        // The extension lists the tab in front first.
        guard let tab = tabs.first, tab["active"] as? Bool == true else { return nil }
        return FrontTab(url: tab["url"] as? String ?? "", loading: tab["status"] as? String == "loading")
    }

    func request(_ method: String, params: [String: Any] = [:], timeout: Duration) async throws -> [String: Any] {
        guard let connection else {
            throw Failure(code: "browser_extension_unavailable", message: "The Chrome extension is not connected.")
        }
        let id = nextID
        nextID += 1
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.complete(id, with: .failure(Failure(code: "browser_timeout", message: "Chrome did not answer.")))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                connection.send(data)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(id, with: .failure(CancellationError())) }
        }
    }

    private func accept(_ connection: ChromeSocket.Connection) {
        connection.onMessage = { [weak self, weak connection] data in
            Task { @MainActor in
                guard let self, let connection else { return }
                self.received(data, from: connection)
            }
        }
        connection.onClose = { [weak self, weak connection] in
            Task { @MainActor in
                guard let self, let connection else { return }
                self.greeting.removeAll { $0 === connection }
                if self.connection === connection { self.dropConnection() }
            }
        }
        greeting.append(connection)
        connection.resume()
    }

    private func received(_ data: Data, from connection: ChromeSocket.Connection) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let id = json["id"] as? String, let method = json["method"] as? String {
            return answer(id: id, method: method, params: json["params"] as? [String: Any] ?? [:], on: connection)
        }
        guard let id = json["id"] as? Int, connection === self.connection else { return }
        if let result = json["result"] as? [String: Any] {
            complete(id, with: .success(result))
        } else {
            let error = json["error"] as? [String: Any]
            complete(id, with: .failure(Failure(code: error?["code"] as? String ?? "browser_error",
                                                message: error?["message"] as? String ?? "Chrome failed.")))
        }
    }

    /// The extension's own requests: its hello, and its pings to check that the app is alive. Notifications
    /// (tabs and debugger events) are not used yet.
    private func answer(id: String, method: String, params: [String: Any], on connection: ChromeSocket.Connection) {
        var reply: [String: Any] = ["id": id]
        switch method {
        case "hello":
            if params["protocol"] as? Int == Self.protocolVersion {
                // One Chrome profile at a time: the one that said hello last.
                if let old = self.connection, old !== connection {
                    dropConnection()
                    old.shutdown()
                }
                greeting.removeAll { $0 === connection }
                self.connection = connection
                reply["result"] = ["protocol": Self.protocolVersion]
                EngineLog.log.info("chrome extension connected")
            } else {
                reply["error"] = ["code": "protocol_mismatch",
                                  "message": "Open Voice Cursor needs extension protocol \(Self.protocolVersion)."]
            }
        case "ping":
            reply["result"] = [String: Any]()
        default:
            reply["error"] = ["code": "unknown_method", "message": "Open Voice Cursor does not offer \(method)."]
        }
        if let data = try? JSONSerialization.data(withJSONObject: reply) { connection.send(data) }
    }

    private func dropConnection() {
        connection = nil
        for id in Array(pending.keys) {
            complete(id, with: .failure(Failure(code: "browser_extension_unavailable",
                                                message: "The Chrome extension disconnected.")))
        }
    }

    private func complete(_ id: Int, with result: Result<[String: Any], Error>) {
        pending.removeValue(forKey: id)?.resume(with: result)
    }
}

// MARK: - The native messaging host

extension ChromeLink {
    nonisolated static var supportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Open Voice Cursor/BrowserBridge", directoryHint: .isDirectory)
    }

    /// Chrome reads a user's hosts from the folder of each of its channels.
    nonisolated static var manifestFolders: [URL] {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return ["Google/Chrome", "Google/Chrome Beta", "Google/Chrome Dev", "Google/Chrome Canary"]
            .map { support.appending(path: $0, directoryHint: .isDirectory) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { $0.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory) }
    }

    nonisolated static func hostScript(socketPath: String) -> String {
        // nc relays Chrome's stdio to the socket unchanged; exec keeps Chrome as its parent.
        "#!/bin/sh\nexec /usr/bin/nc -U '\(socketPath.replacingOccurrences(of: "'", with: "'\\''"))'\n"
    }

    nonisolated static func manifest(hostPath: String) -> [String: Any] {
        ["name": hostName, "description": "Open Voice Cursor", "path": hostPath, "type": "stdio",
         "allowed_origins": extensionIDs.map { "chrome-extension://\($0)/" }]
    }

    /// A manifest another app wrote (VoiceCursor's) is left as it is.
    nonisolated static func isFree(_ manifest: URL, hostPath: String) -> Bool {
        guard let data = try? Data(contentsOf: manifest) else { return true }
        let current = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return current?["path"] as? String == hostPath
    }

    nonisolated static func installHost(socketPath: String, folders: [URL] = manifestFolders) throws {
        let fileManager = FileManager.default
        let folder = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let host = folder.appending(path: "native-host")
        try Data(hostScript(socketPath: socketPath).utf8).write(to: host, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: host.path)
        let data = try JSONSerialization.data(withJSONObject: manifest(hostPath: host.path),
                                              options: [.prettyPrinted, .sortedKeys])
        for folder in folders {
            let target = folder.appending(path: "\(hostName).json")
            guard isFree(target, hostPath: host.path), (try? Data(contentsOf: target)) != data else { continue }
            try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: target, options: .atomic)
        }
    }
}
