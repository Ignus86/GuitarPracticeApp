// swift-tools-version:6.0
// iOS-only module: AVAudioSession, AVAudioEngine, AUv3 hosting. Built and tested by the macOS CI job.
import PackageDescription

let package = Package(
    name: "AudioEngine",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "AudioEngine", targets: ["AudioEngine"]),
    ],
    dependencies: [
        .package(path: "../AudioCore"),
    ],
    targets: [
        .target(name: "AudioEngine", dependencies: ["AudioCore"]),
    ]
)
