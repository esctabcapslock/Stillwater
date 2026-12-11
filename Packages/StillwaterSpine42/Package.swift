// swift-tools-version: 5.9
import PackageDescription

/// Loader, playback wrapper, hit testing and controller for Spine 4.2 exports, drawn by StillwaterSpineMetal.
/// Talks to the runtime only through the public C header of the core library.
let package = Package(
    name: "StillwaterSpine42",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "StillwaterSpine42", type: .dynamic, targets: ["StillwaterSpine42"])
    ],
    dependencies: [
        .package(path: "../Spine42Core"),
        .package(path: "../StillwaterSpineMetal")
    ],
    targets: [
        .target(
            name: "StillwaterSpine42",
            dependencies: [
                .product(name: "Spine42Core", package: "Spine42Core"),
                .product(name: "StillwaterSpineMetal", package: "StillwaterSpineMetal")
            ]
        ),
        .testTarget(
            name: "StillwaterSpine42Tests",
            dependencies: ["StillwaterSpine42"]
        )
    ]
)
