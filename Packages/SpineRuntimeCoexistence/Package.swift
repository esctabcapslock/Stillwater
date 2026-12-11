// swift-tools-version: 5.9
import PackageDescription

/// Loads the 4.2 and 4.3 wrappers, and so both runtime cores, into one test process.
let package = Package(
    name: "SpineRuntimeCoexistence",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(path: "../StillwaterSpine42"),
        .package(path: "../StillwaterSpine43"),
        .package(path: "../StillwaterSpineMetal")
    ],
    targets: [
        .testTarget(
            name: "SpineRuntimeCoexistenceTests",
            dependencies: [
                .product(name: "StillwaterSpine42", package: "StillwaterSpine42"),
                .product(name: "StillwaterSpine43", package: "StillwaterSpine43"),
                .product(name: "StillwaterSpineMetal", package: "StillwaterSpineMetal")
            ]
        )
    ]
)
