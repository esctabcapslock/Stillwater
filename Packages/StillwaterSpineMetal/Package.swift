// swift-tools-version: 5.9
import PackageDescription

/// Metal renderer, view and frame capture shared by every Spine runtime version.
/// It draws neutral batches and never talks to a Spine runtime itself.
let package = Package(
    name: "StillwaterSpineMetal",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "StillwaterSpineMetal", type: .dynamic, targets: ["StillwaterSpineMetal"])
    ],
    targets: [
        .target(name: "StillwaterSpineMetal"),
        .testTarget(name: "StillwaterSpineMetalTests", dependencies: ["StillwaterSpineMetal"])
    ]
)
