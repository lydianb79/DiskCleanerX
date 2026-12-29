// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DiskCleanerX",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "DiskCleanerX", targets: ["DiskCleanerX"]),
        // Used by DiskCleanerX.xcodeproj.
        .library(name: "CleanerCore", targets: ["CleanerCore"]),
    ],
    targets: [
        // All file-system logic lives here so it can be unit tested in isolation.
        .target(name: "CleanerCore"),
        // SwiftUI user interface.
        .executableTarget(name: "DiskCleanerX", dependencies: ["CleanerCore"]),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ]
)
