// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Speakmore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "Speakmore",
            dependencies: [
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts",
                         condition: .when(platforms: [.macOS])),
            ],
            path: "Sources/Speakmore",
            exclude: [
                "App/Info.plist",
                "AgentRuntime/README.md",
                "Secretary/README.md",
                "Secretary/DESIGN.md",
                "Secretary/Service/README.md",
                "Secretary/Demos/README.md",
                "Wishlist/README.md",
            ],
            resources: [
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/Scripts"),
            ],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon", .when(platforms: [.macOS])),
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("Vision", .when(platforms: [.macOS])),
                .linkedFramework("UIKit", .when(platforms: [.iOS])),
            ]
        ),
        .testTarget(
            name: "SpeakmoreTests",
            dependencies: ["Speakmore"],
            path: "Tests/SpeakmoreTests"
        )
    ]
)
