// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "Timeline",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Timeline", targets: ["Timeline"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
    ],
    targets: [
        .target(name: "Timeline", dependencies: ["TabModel"]),
        .testTarget(name: "TimelineTests", dependencies: ["Timeline", "TabModel"]),
    ]
)
