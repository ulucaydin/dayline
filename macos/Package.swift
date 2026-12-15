// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DaylineMac",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "DaylineCore", targets: ["DaylineCore"]),
        .executable(name: "Dayline", targets: ["DaylineApp"]),
        .executable(name: "DaylineCoreTests", targets: ["DaylineCoreTests"]),
    ],
    targets: [
        .target(
            name: "DaylineCore",
            path: "Sources/DaylineCore",
            linkerSettings: [
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Network"),
            ]
        ),
        .executableTarget(
            name: "DaylineApp",
            dependencies: ["DaylineCore"],
            path: "Sources/DaylineApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .executableTarget(
            name: "DaylineCoreTests",
            dependencies: ["DaylineCore"],
            path: "Tests/DaylineCoreTests"
        ),
    ]
)
