// swift-tools-version: 6.2
// Xcode before 26.4 cannot turn on package traits for a project's dependencies, and
// FluidAudio only compiles its speech code with the TTS trait. This package turns the
// traits on and passes the module through, as FluidAudio's documentation describes.
import PackageDescription

let package = Package(
    name: "FluidAudioShim",
    platforms: [.macOS(.v15)],
    products: [.library(name: "FluidAudioShim", targets: ["FluidAudioShim"])],
    dependencies: [
        // The same traits as FluidAudio's defaults, minus diarization, which the app never uses.
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8",
            traits: ["TTS", "NemoTextProcessing"])
    ],
    targets: [
        .target(name: "FluidAudioShim", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")])
    ]
)
