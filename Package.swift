// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TaskPulse",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TaskPulseCore", targets: ["TaskPulseCore"]),
        .executable(name: "TaskPulse", targets: ["TaskPulse"]),
        .executable(name: "taskpulse-check", targets: ["taskpulse-check"])
    ],
    dependencies: [
        // Shared LAN protocol models, also used by the iPhone and Apple Watch apps.
        .package(path: "Apple/TaskPulseKit")
    ],
    targets: [
        .target(name: "TaskPulseCore"),
        .target(name: "TaskPulseLAN", dependencies: ["TaskPulseCore", .product(name: "TaskPulseKit", package: "TaskPulseKit")]),
        .executableTarget(name: "TaskPulse", dependencies: ["TaskPulseCore", "TaskPulseLAN"]),
        .executableTarget(name: "taskpulse-check", dependencies: ["TaskPulseCore", "TaskPulseLAN",
                                                                .product(name: "TaskPulseKit", package: "TaskPulseKit")])
    ]
)
