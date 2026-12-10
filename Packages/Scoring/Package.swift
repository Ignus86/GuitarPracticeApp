// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "Scoring",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Scoring", targets: ["Scoring"]),
    ],
    targets: [
        .target(name: "Scoring"),
        .testTarget(name: "ScoringTests", dependencies: ["Scoring"]),
    ]
)
