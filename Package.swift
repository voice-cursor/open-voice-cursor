// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenVoiceCursor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OpenVoiceCursorApp", targets: ["OpenVoiceCursorApp"]),
    ],
    targets: [
        // The app: windows, settings, permissions and the life of a session.
        .executableTarget(name: "OpenVoiceCursorApp", dependencies: ["CodingAgents", "LiveEngine", "MacDesktop", "Providers"]),
        // A live session: pictures, the model's connection, the microphone's words and real input.
        .target(name: "LiveEngine", dependencies: ["CodingAgents", "LiveExecution", "Providers"],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        // What a live session decides without the operating system: commands, words heard, tasks, recovery.
        .target(name: "LiveExecution"),
        // The Codex and Claude Code sessions of this Mac and of computers reached over ssh: list, read, write, start and stop them.
        .target(name: "CodingAgents"),
        // Model and voice services: what they are, how to reach them and whether they work.
        .target(name: "Providers"),
        // macOS permissions, and whether macOS still lets the app see the user's input.
        .target(name: "MacDesktop"),

        .testTarget(name: "OpenVoiceCursorAppTests", dependencies: ["OpenVoiceCursorApp", "LiveEngine", "Providers"]),
        .testTarget(name: "LiveEngineTests", dependencies: ["CodingAgents", "LiveEngine", "LiveExecution", "Providers"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "CodingAgentsTests", dependencies: ["CodingAgents"]),
        .testTarget(name: "LiveExecutionTests", dependencies: ["LiveExecution"]),
        .testTarget(name: "ProvidersTests", dependencies: ["Providers"]),
        .testTarget(name: "MacDesktopTests", dependencies: ["MacDesktop"]),
    ],
    swiftLanguageModes: [.v5]
)
