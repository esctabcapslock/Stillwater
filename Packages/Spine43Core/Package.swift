// swift-tools-version: 5.9
import PackageDescription

/// Builds the unmodified Spine 4.3 C++ core and its generated C API as a dynamic library.
/// The upstream sources stay untouched in Vendor/ and are reached through a symlink.
let package = Package(
    name: "Spine43Core",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "Spine43Core", type: .dynamic, targets: ["SpineC"])
    ],
    targets: [
        .target(
            name: "SpineC",
            path: "Sources/upstream/SpineC",
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("c++")]
        )
    ],
    cxxLanguageStandard: .cxx11
)
