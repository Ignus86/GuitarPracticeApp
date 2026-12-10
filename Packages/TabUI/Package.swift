// swift-tools-version:6.0
// Tablature display. The layout logic is pure (tested on Linux/Windows); the SwiftUI view is compiled only
// where SwiftUI exists (iOS/macOS).
import PackageDescription

let package = Package(
    name: "TabUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TabUI", targets: ["TabUI"]),
    ],
    dependencies: [
        .package(path: "../TabModel"),
        .package(path: "../Timeline"),
        .package(path: "../Scoring"),
    ],
    targets: [
        .target(name: "TabUI", dependencies: ["TabModel", "Timeline", "Scoring"]),
        .testTarget(name: "TabUITests", dependencies: ["TabUI", "TabModel", "Timeline", "Scoring"]),
    ]
)
