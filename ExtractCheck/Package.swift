// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ExtractCheck",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "ExtractCheck"),
        .testTarget(name: "ExtractCheckTests", dependencies: ["ExtractCheck"]),
    ]
)
