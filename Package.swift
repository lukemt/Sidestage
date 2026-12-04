// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sidestage",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SidestageCore", targets: ["SidestageCore"]),
        .library(name: "SidestageSystem", targets: ["SidestageSystem"]),
        .executable(name: "Sidestage", targets: ["Sidestage"]),
        .executable(name: "sidestage-discord", targets: ["SidestageDiscord"]),
    ],
    targets: [
        .target(
            name: "SidestageCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "SidestageSystem",
            dependencies: ["SidestageCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Network"),
            ]
        ),
        .executableTarget(
            name: "Sidestage",
            dependencies: ["SidestageCore", "SidestageSystem"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        // The Discord helper: a separate program that only speaks Sidestage's HTTP API.
        .target(
            name: "SidestageDiscordKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "SidestageDiscord",
            dependencies: ["SidestageDiscordKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SidestageDiscordKitTests",
            dependencies: ["SidestageDiscordKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SidestageCoreTests",
            dependencies: ["SidestageCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SidestageSystemTests",
            dependencies: ["SidestageSystem", "SidestageCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SidestageTests",
            dependencies: ["Sidestage", "SidestageSystem", "SidestageCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
