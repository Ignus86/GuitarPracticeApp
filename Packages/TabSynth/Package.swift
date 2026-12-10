// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "TabSynth",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TabSynth", targets: ["TabSynth"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../Timeline"),
    ],
    targets: [
        .target(name: "TabSynth", dependencies: ["TabModel", "Timeline"]),
        .testTarget(name: "TabSynthTests", dependencies: ["TabSynth", "TabModel", "Timeline"]),
    ]
)
