// swift-tools-version:6.0
// Pure module (Swift + a tiny C11-atomics target): builds and tests on Linux and Windows.
// Real-time building blocks shared by the iOS AudioEngine and the fake engine used in tests/simulator.
import PackageDescription

let package = Package(
    name: "AudioCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AudioCore", targets: ["AudioCore"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../Timeline"),
        .package(path: "../TabSynth"),
        .package(path: "../PracticeCore"),
    ],
    targets: [
        .target(name: "CAtomics"),
        .target(name: "AudioCore", dependencies: ["CAtomics", "TabSynth", "PracticeCore", "Timeline"]),
        .testTarget(name: "AudioCoreTests", dependencies: ["AudioCore", "PracticeCore", "TabModel", "Timeline", "TabSynth"]),
    ]
)
