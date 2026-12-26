// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AudiobookCheck",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")
    ],
    targets: [
        .executableTarget(
            name: "AudiobookCheck",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        )
    ]
)
