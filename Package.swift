// swift-tools-version:6.0
import PackageDescription

// Los destinos del paquete. Core no conoce AppKit: `swift test` corre sin micrófono, teclado ni ventanas.
let package = Package(
    name: "SkyWhisper",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SkyWhisperCore", resources: [.process("Resources")]),
        .target(name: "SkyWhisperPlatform", dependencies: ["SkyWhisperCore"]),
        .target(name: "SkyWhisperInstall", dependencies: ["SkyWhisperCore"]),
        .executableTarget(name: "SkyWhisper", dependencies: ["SkyWhisperCore", "SkyWhisperPlatform", "SkyWhisperInstall"]),
        .executableTarget(name: "SkyWhisperFixture", dependencies: ["SkyWhisperPlatform"]),
        .testTarget(name: "SkyWhisperCoreTests", dependencies: ["SkyWhisperCore"]),
        .testTarget(name: "SkyWhisperPlatformTests", dependencies: ["SkyWhisperPlatform"]),
        .testTarget(name: "SkyWhisperInstallTests", dependencies: ["SkyWhisperInstall"]),
    ],
    swiftLanguageModes: [.v5]
)
