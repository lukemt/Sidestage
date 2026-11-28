// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sidestage",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SidestageCore", targets: ["SidestageCore"]),
        .library(name: "SidestageSystem", targets: ["SidestageSystem"]),
        .executable(name: "Sidestage", targets: ["Sidestage"]),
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
