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
        .executableTarget(
            name: "AudioHandoffMac",
            dependencies: [],
            path: "Sources",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("AppKit"),
                .linkedFramework("Network"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("UserNotifications")
            ]
        )
    ]
)
