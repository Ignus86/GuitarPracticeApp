// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "PitchDSP",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PitchDSP", targets: ["PitchDSP"]),
    ],
    targets: [
        .target(name: "PitchDSP"),
        .testTarget(name: "PitchDSPTests", dependencies: ["PitchDSP"]),
    ]
)
