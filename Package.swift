// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OpenVoiceCursor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OpenVoiceCursorCore", targets: ["OpenVoiceCursorCore"]),
        .library(name: "MacDesktop", targets: ["MacDesktop"]),
        .library(name: "Providers", targets: ["Providers"]),
        .library(name: "LiveBrain", targets: ["LiveBrain"]),
        .library(name: "LiveExecution", targets: ["LiveExecution"]),
        .library(name: "LiveEngine", targets: ["LiveEngine"]),
        .executable(name: "OpenVoiceCursorApp", targets: ["OpenVoiceCursorApp"]),
    ],
    targets: [
        .target(name: "OpenVoiceCursorCore"),
        .target(name: "MacDesktop", dependencies: ["OpenVoiceCursorCore"]),
        .target(name: "Providers", dependencies: ["OpenVoiceCursorCore"]),
        .target(name: "LiveBrain", dependencies: ["OpenVoiceCursorCore", "Providers"]),
        // What a live session decides without the operating system: commands, words heard, tasks, recovery.
        .target(name: "LiveExecution"),
        // The live session itself: pictures, the model's connection, the microphone's words and real input.
        .target(name: "LiveEngine", dependencies: ["LiveExecution", "Providers"],
                swiftSettings: [.defaultIsolation(MainActor.self)]),
        .executableTarget(name: "OpenVoiceCursorApp", dependencies: ["OpenVoiceCursorCore", "MacDesktop", "Providers", "LiveBrain", "LiveEngine"]),
        .testTarget(name: "LiveExecutionTests", dependencies: ["LiveExecution"]),
        .testTarget(name: "LiveEngineTests", dependencies: ["LiveEngine", "LiveExecution", "Providers"],
                    swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "CoreTests", dependencies: ["OpenVoiceCursorCore"]),
        .testTarget(name: "MacTests", dependencies: ["MacDesktop", "OpenVoiceCursorCore"]),
        .testTarget(name: "ProviderTests", dependencies: ["Providers", "OpenVoiceCursorCore"]),
        .testTarget(name: "LiveBrainTests", dependencies: ["LiveBrain", "Providers", "OpenVoiceCursorCore"]),
        .testTarget(name: "AppTests", dependencies: ["OpenVoiceCursorApp", "OpenVoiceCursorCore"]),
    ],
    swiftLanguageModes: [.v5]
)
