// swift-tools-version: 5.9
import PackageDescription

/// Loader, playback wrapper, hit testing and controller for Spine 4.3 exports, drawn by StillwaterSpineMetal.
/// Talks to the runtime only through the public generated C API of the core library.
let package = Package(
    name: "StillwaterSpine43",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "StillwaterSpine43", type: .dynamic, targets: ["StillwaterSpine43"])
    ],
    dependencies: [
        .package(path: "../Spine43Core"),
        .package(path: "../StillwaterSpineMetal")
    ],
    targets: [
        .target(
            name: "StillwaterSpine43",
            dependencies: [
                .product(name: "Spine43Core", package: "Spine43Core"),
                .product(name: "StillwaterSpineMetal", package: "StillwaterSpineMetal")
            ]
        ),
        .testTarget(
            name: "StillwaterSpine43Tests",
            dependencies: ["StillwaterSpine43"]
        )
    ]
)
