// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "TabModel",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TabModel", targets: ["TabModel"]),
    ],
    targets: [
        .target(name: "TabModel"),
        .testTarget(name: "TabModelTests", dependencies: ["TabModel"]),
    ]
)
