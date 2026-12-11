import Metal
@testable import StillwaterSpineMetal
import XCTest

final class ShaderLibraryTests: XCTestCase {
    func testRenderersOfOneDeviceShareOneCompiledLibrary() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let first = try SpineMetalRenderer(device: device)
        let second = try SpineMetalRenderer(device: device)
        XCTAssertTrue(first.library === second.library)
        XCTAssertNotNil(first.library.makeFunction(name: SpineShaderSource.vertexFunction))
        XCTAssertNotNil(first.library.makeFunction(name: SpineShaderSource.fragmentFunction))
    }
}
