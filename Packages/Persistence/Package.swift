// swift-tools-version:6.0
// Pure module (Foundation only): builds and tests on Linux and Windows. The app passes the Documents folder.
import PackageDescription

let package = Package(
    name: "Persistence",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Persistence", targets: ["Persistence"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../PracticeCore"),
        .package(path: "../TabImport"),
        .package(path: "../Scoring"),
    ],
    targets: [
        .target(name: "Persistence", dependencies: ["TabModel", "PracticeCore", "TabImport"]),
        .testTarget(name: "PersistenceTests", dependencies: ["Persistence", "TabModel", "PracticeCore", "Scoring", "TabImport"]),
    ]
)
