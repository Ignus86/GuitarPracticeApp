// swift-tools-version:6.0
// Test-only package: end-to-end chain Timeline → TabSynth → PitchDSP → Scoring on synthetic audio.
// It depends on every pure module; no module depends on it.
import PackageDescription

let package = Package(
    name: "IntegrationTests",
    platforms: [.iOS(.v17), .macOS(.v14)],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../Timeline"),
        .package(path: "../TabSynth"),
        .package(path: "../PitchDSP"),
        .package(path: "../Scoring"),
    ],
    targets: [
        .testTarget(name: "IntegrationTests", dependencies: ["TabModel", "Timeline", "TabSynth", "PitchDSP", "Scoring"]),
    ]
)
