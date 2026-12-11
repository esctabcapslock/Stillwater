// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Stillwater",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Stillwater", targets: ["Stillwater"])
    ],
    dependencies: [
        .package(path: "Packages/StillwaterSpine42"),
        .package(path: "Packages/StillwaterSpine43"),
        .package(path: "Packages/StillwaterSpineMetal")
    ],
    targets: [
        .executableTarget(
            name: "Stillwater",
            dependencies: [
                .product(name: "StillwaterSpine42", package: "StillwaterSpine42"),
                .product(name: "StillwaterSpine43", package: "StillwaterSpine43"),
                .product(name: "StillwaterSpineMetal", package: "StillwaterSpineMetal")
            ],
            path: "Sources/Stillwater",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "StillwaterTests",
            dependencies: [
                "Stillwater",
                .product(name: "StillwaterSpineMetal", package: "StillwaterSpineMetal")
            ]
        )
    ]
)
