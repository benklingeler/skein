// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "TerminalPrototype",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(url: "https://github.com/Lakr233/libghostty-spm", exact: "2.2.2026122402"),
    ],
    targets: [
        .executableTarget(
            name: "TerminalPrototype",
            dependencies: [
                "SkeinLink",
                .product(name: "GhosttyKit", package: "libghostty-spm"),
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "GhosttyTheme", package: "libghostty-spm"),
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(name: "sk", dependencies: ["SkeinLink"]),
        // What the app and the sk command say to each other.
        .target(name: "SkeinLink"),
        .testTarget(
            name: "TerminalPrototypeTests",
            dependencies: ["TerminalPrototype", "SkeinLink"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
    ],
    swiftLanguageModes: [.v6]
)
