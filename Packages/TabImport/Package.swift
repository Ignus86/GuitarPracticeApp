// swift-tools-version:6.0
// Pure Swift module: must build and test on Linux and Windows (no Apple-only frameworks).
import PackageDescription

let package = Package(
    name: "TabImport",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TabImport", targets: ["TabImport"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
    ],
    targets: [
        .target(name: "TabImport", dependencies: ["TabModel"]),
        .testTarget(name: "TabImportTests", dependencies: ["TabImport", "TabModel"]),
    ]
)
