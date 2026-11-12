// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AudioHandoffMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "AudioHandoffMac", targets: ["AudioHandoffMac"])
    ],
    dependencies: [],
    targets: [
        // Pure presentation layer: value types, copy and presenters. No AppKit, no coordinator.
        .target(
            name: "AudioHandoffPresentation",
            path: "Sources/Presentation"
        ),
        .executableTarget(
            name: "AudioHandoffMac",
            dependencies: ["AudioHandoffPresentation"],
            path: "Sources",
            exclude: ["Presentation"],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("AppKit"),
                .linkedFramework("Network"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "AudioHandoffPresentationTests",
            dependencies: ["AudioHandoffPresentation"],
            path: "Tests/AudioHandoffPresentationTests"
        )
    ]
)
