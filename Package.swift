// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "AITokenUsage",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AITokenUsage", targets: ["AITokenUsage"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        .target(name: "AITokenUsageCore"),
        .executableTarget(
            name: "AITokenUsage",
            dependencies: ["AITokenUsageCore", .product(name: "Sparkle", package: "Sparkle")],
            // The bundle keeps Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "AITokenUsageCoreTests", dependencies: ["AITokenUsageCore"]),
    ]
)
