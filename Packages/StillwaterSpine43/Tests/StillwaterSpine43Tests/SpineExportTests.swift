import CoreGraphics
import Metal
import SpineC
@testable import StillwaterSpine43
import XCTest

/// Loads a Spine 4.3 export named by `SPINE43_SKELETON` and `SPINE43_ATLAS` and drives it without a window.
/// Export files are not kept in the repository; the tests skip when the variables are not set.
@MainActor
final class SpineExportTests: XCTestCase {
    private var export: (skeleton: URL, atlas: URL)!

    override func setUp() async throws {
        guard let found = Self.firstExport() else {
            throw XCTSkip("Set SPINE43_SKELETON and SPINE43_ATLAS to a Spine 4.3 export to run these tests.")
        }
        export = found
    }

    func testAnimationNamesAreRead() async throws {
        let asset = try await SpineAsset.load(atlasURL: export.atlas, skeletonURL: export.skeleton)
        XCTAssertFalse(asset.animations.isEmpty)
        XCTAssertTrue(asset.animations.allSatisfy { !$0.name.isEmpty })
        XCTAssertFalse(asset.pageTextures.isEmpty)
    }

    func testUpdatedPoseProducesBatches() async throws {
        let asset = try await SpineAsset.load(atlasURL: export.atlas, skeletonURL: export.skeleton)
        let instance = SpineInstance(asset: asset)
        let animation = try XCTUnwrap(asset.animations.first)
        instance.playback.play(animation, track: 0, loop: true)
        for _ in 0 ..< 10 {
            instance.step(by: 1 / 60)
        }
        let batches = SpineBatchList(first: spine_skeleton_drawable_render(instance.handle))
        XCTAssertGreaterThan(batches.count, 0)
        XCTAssertGreaterThan(batches.vertexCount, 0)
        XCTAssertGreaterThan(batches.indexCount, 0)
        XCTAssertEqual(batches.indexCount % 3, 0)
        let bounds = instance.skeleton.bounds
        XCTAssertGreaterThan(bounds.width, 0)
        XCTAssertGreaterThan(bounds.height, 0)
    }

    func testCaptureMatchesDrawableSize() async throws {
        let asset = try await SpineAsset.load(atlasURL: export.atlas, skeletonURL: export.skeleton)
        let instance = SpineInstance(asset: asset)
        instance.step(by: 0)
        let controller = SpineSceneController(instance: instance, visibleRegion: instance.skeleton.bounds.insetBy(
            dx: -10,
            dy: -10
        ))
        controller.on(.prepare) { controller in
            if let animation = controller.animations.first {
                controller.playback.play(animation, track: 0, loop: true)
            }
        }
        let view = try SpineMetalView(controller: controller)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 640, height: 480)
        view.sampleCount = 4
        view.isPaused = true
        XCTAssertNil(view.captureFrameImage(), "No frame has been drawn yet.")

        for _ in 0 ..< 3 {
            view.draw()
        }
        let image = try XCTUnwrap(view.captureFrameImage())
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 480)
        XCTAssertGreaterThan(Self.coveredPixelCount(image), 0, "The capture should contain the character.")
    }

    private static func coveredPixelCount(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        var covered = 0
        // BGRA: alpha is the fourth byte of each pixel.
        for row in 0 ..< image.height {
            for column in 0 ..< image.width where bytes[row * image.bytesPerRow + column * 4 + 3] > 0 {
                covered += 1
            }
        }
        return covered
    }

    private static func firstExport() -> (skeleton: URL, atlas: URL)? {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE43_SKELETON"], let atlas = environment["SPINE43_ATLAS"],
              FileManager.default.fileExists(atPath: skeleton), FileManager.default.fileExists(atPath: atlas)
        else { return nil }
        return (URL(fileURLWithPath: skeleton), URL(fileURLWithPath: atlas))
    }
}
