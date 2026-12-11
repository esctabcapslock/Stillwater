import CoreGraphics
import StillwaterSpine42
import StillwaterSpine43
import StillwaterSpineMetal
import XCTest

/// Drives a 4.2 and a 4.3 skeleton side by side in one process. Both cores export the same C function
/// names, so each wrapper must still reach its own core: interleaved updates must yield the same draw
/// batches as updating each skeleton on its own.
@MainActor
final class SpineRuntimeCoexistenceTests: XCTestCase {
    private static let frames = 30
    private static let delta: Float = 1 / 60

    func testInterleavedUpdatesMatchSoloUpdates() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton42 = environment["SPINE42_SKELETON"], let atlas42 = environment["SPINE42_ATLAS"],
              let skeleton43 = environment["SPINE43_SKELETON"], let atlas43 = environment["SPINE43_ATLAS"]
        else {
            throw XCTSkip("Set SPINE42_SKELETON, SPINE42_ATLAS, SPINE43_SKELETON and SPINE43_ATLAS.")
        }
        let asset42 = try await StillwaterSpine42.SpineAsset.load(
            atlasURL: URL(fileURLWithPath: atlas42),
            skeletonURL: URL(fileURLWithPath: skeleton42)
        )
        let asset43 = try await StillwaterSpine43.SpineAsset.load(
            atlasURL: URL(fileURLWithPath: atlas43),
            skeletonURL: URL(fileURLWithPath: skeleton43)
        )
        let animation42 = try XCTUnwrap(
            environment["SPINE42_ANIMATION"].flatMap(asset42.animation(named:)) ?? asset42.animations.first
        )
        let animation43 = try XCTUnwrap(
            environment["SPINE43_ANIMATION"].flatMap(asset43.animation(named:)) ?? asset43.animations.first
        )
        let make42 = {
            let instance = StillwaterSpine42.SpineInstance(asset: asset42)
            instance.playback.play(animation42, track: 0, loop: true)
            return instance
        }
        let make43 = {
            let instance = StillwaterSpine43.SpineInstance(asset: asset43)
            instance.playback.play(animation43, track: 0, loop: true)
            return instance
        }

        let solo42 = Self.run(make42(), update: { $0.step(by: Self.delta) })
        let solo43 = Self.run(make43(), update: { $0.step(by: Self.delta) })

        let interleaved42 = make42()
        let interleaved43 = make43()
        var mixed42: [Int] = []
        var mixed43: [Int] = []
        for _ in 0 ..< Self.frames {
            interleaved42.step(by: Self.delta)
            interleaved43.step(by: Self.delta)
            mixed42.append(Self.vertexCount(interleaved42))
            mixed43.append(Self.vertexCount(interleaved43))
        }

        print("4.2 \(animation42.name) vertices per frame: \(mixed42)")
        print("4.3 \(animation43.name) vertices per frame: \(mixed43)")
        XCTAssertTrue(mixed42.allSatisfy { $0 > 0 })
        XCTAssertTrue(mixed43.allSatisfy { $0 > 0 })
        XCTAssertEqual(mixed42, solo42)
        XCTAssertEqual(mixed43, solo43)
        XCTAssertEqual(interleaved43.playback.current(track: 0)?.animationName, animation43.name)
        XCTAssertEqual(interleaved42.playback.current(track: 0)?.animationName, animation42.name)
    }

    private static func run<Instance: SpineFrameSource>(_ instance: Instance, update: (Instance) -> Void) -> [Int] {
        (0 ..< frames).map { _ in
            update(instance)
            return vertexCount(instance)
        }
    }

    private static func vertexCount(_ source: SpineFrameSource) -> Int {
        var total = 0
        source.withDrawBatches { batches in
            total = batches.reduce(0) { $0 + $1.vertexCount }
        }
        return total
    }
}
