import Foundation
import Metal

/// The compiled shaders, built once per device and shared by every renderer. A library never changes after it is
/// built, so every view and offscreen capture on a device can use the same one.
enum SpineShaderLibrary {
    private static let lock = NSLock()
    private static var libraries: [UInt64: MTLLibrary] = [:]

    static func library(for device: MTLDevice) throws -> MTLLibrary {
        lock.lock()
        defer { lock.unlock() }
        if let existing = libraries[device.registryID] { return existing }
        let library = try device.makeLibrary(source: SpineShaderSource.code, options: nil)
        libraries[device.registryID] = library
        return library
    }
}
