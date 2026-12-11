import CoreGraphics
import Metal
import SpineCppLite
@testable import StillwaterSpine42
import XCTest

/// Loads a Spine 4.2 export from the repository's untracked `data/` folder and drives it without a window.
@MainActor
final class SpineExportTests: XCTestCase {
    private var export: (skeleton: URL, atlas: URL)!

    override func setUp() async throws {
        guard let found = Self.firstExport() else {
            throw XCTSkip("No Spine 4.2 export with an atlas was found under data/.")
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

    /// The first `.skel` under `data/` whose header names version 4.2 and that has a `.atlas` beside it.
    private static func firstExport() -> (skeleton: URL, atlas: URL)? {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../../../data")
            .standardizedFileURL
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        let skeletons = files.filter { $0.pathExtension == "skel" }.sorted { $0.path < $1.path }
        for skeleton in skeletons where isVersion42(skeleton) {
            let atlas = skeleton.deletingPathExtension().appendingPathExtension("atlas")
            if FileManager.default.fileExists(atPath: atlas.path) { return (skeleton, atlas) }
        }
        return nil
    }

    private static func isVersion42(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let header = try? handle.read(upToCount: 64)
        else { return false }
        // Latin-1 maps every byte, so the binary parts of the header cannot make the conversion fail.
        return String(bytes: header, encoding: .isoLatin1)?.contains("4.2.") ?? false
    }
}
