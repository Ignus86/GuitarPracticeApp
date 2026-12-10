// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "PracticeCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PracticeCore", targets: ["PracticeCore"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../Timeline"),
        .package(path: "../TabSynth"),
        .package(path: "../PitchDSP"),
        .package(path: "../Scoring"),
    ],
    targets: [
        .target(name: "PracticeCore", dependencies: ["TabModel", "Timeline", "TabSynth", "PitchDSP", "Scoring"]),
        .testTarget(name: "PracticeCoreTests", dependencies: ["PracticeCore", "TabModel", "Timeline", "TabSynth", "PitchDSP", "Scoring"]),
    ]
)
