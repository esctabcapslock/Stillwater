// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Stillwater",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Stillwater", targets: ["Stillwater"])
    ],
    dependencies: [
        .package(path: "Vendor/spine-runtimes"),
        .package(path: "Vendor/spine-runtimes-4.2")
    ],
    targets: [
        .executableTarget(
            name: "Stillwater",
            dependencies: [
                .product(name: "SpineiOS", package: "spine-runtimes"),
                .product(name: "Spine42Mac", package: "spine-runtimes-4.2")
            ],
            path: "Sources/Stillwater",
            resources: [.process("Resources")]
        )
    ]
)
