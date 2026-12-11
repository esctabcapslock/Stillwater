// swift-tools-version: 5.9
import PackageDescription

/// Builds the unmodified Spine 4.2 C++ core and its C header as a dynamic library.
/// The upstream sources stay untouched in Vendor/ and are reached through a symlink.
let package = Package(
    name: "Spine42Core",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "Spine42Core", type: .dynamic, targets: ["SpineCppLite"])
    ],
    targets: [
        .target(
            name: "SpineCppLite",
            path: "Sources/upstream/SpineCppLite",
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("c++")]
        )
    ],
    cxxLanguageStandard: .cxx11
)
