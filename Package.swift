// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacCleaner",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacCleaner", targets: ["MacCleaner"]),
        // Used by MacCleaner.xcodeproj.
        .library(name: "CleanerCore", targets: ["CleanerCore"]),
    ],
    targets: [
        // All file-system logic lives here so it can be unit tested in isolation.
        .target(name: "CleanerCore"),
        // SwiftUI user interface.
        .executableTarget(name: "MacCleaner", dependencies: ["CleanerCore"]),
        .testTarget(name: "CleanerCoreTests", dependencies: ["CleanerCore"]),
    ]
)
