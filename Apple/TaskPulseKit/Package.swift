// swift-tools-version: 5.9
import PackageDescription

// Client side of the TaskPulse LAN protocol, shared by the iPhone and Apple Watch apps.
// The Mac menu bar app also links it so both ends encode the same models.
let package = Package(
    name: "TaskPulseKit",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "TaskPulseKit", targets: ["TaskPulseKit"]),
        .executable(name: "taskpulsekit-check", targets: ["taskpulsekit-check"])
    ],
    targets: [
        .target(name: "TaskPulseKit"),
        // No XCTest on machines with only the Command Line Tools: assertions run as an executable.
        .executableTarget(name: "taskpulsekit-check", dependencies: ["TaskPulseKit"])
    ]
)
