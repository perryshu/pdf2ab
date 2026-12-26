// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VoiceCheck",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")
    ],
    targets: [
        .executableTarget(
            name: "VoiceCheck",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]
        )
    ]
)
