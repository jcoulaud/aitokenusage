// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "AITokenUsage",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AITokenUsage", targets: ["AITokenUsage"])
    ],
    targets: [
        .target(name: "AITokenUsageCore"),
        .executableTarget(name: "AITokenUsage", dependencies: ["AITokenUsageCore"]),
        .testTarget(name: "AITokenUsageCoreTests", dependencies: ["AITokenUsageCore"]),
    ]
)
