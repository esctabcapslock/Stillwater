import AVFoundation
@testable import Stillwater
import XCTest

@MainActor
final class LockScreenSpineRendererTests: XCTestCase {
    func testLoopLengthIsAWholeNumberOfPeriodsInsideTheLimits() {
        let length = LockScreenSpineRenderer.loopLength(animationDuration:)
        XCTAssertEqual(length(0), LockScreenSpineRenderer.minimumLoopSeconds, "Unknown length uses the minimum")
        XCTAssertEqual(length(0.5), 4, accuracy: 1e-9, "Short animations repeat up to the minimum")
        XCTAssertEqual(length(3), 6, accuracy: 1e-9)
        XCTAssertEqual(length(20), 20, accuracy: 1e-9)
        XCTAssertEqual(length(25), 25, accuracy: 1e-9)
        XCTAssertEqual(length(90), LockScreenSpineRenderer.maximumLoopSeconds, "Longer ones are cut")
        for duration in stride(from: 0.2, through: 29, by: 0.37) {
            let value = length(duration)
            XCTAssertLessThanOrEqual(value, LockScreenSpineRenderer.maximumLoopSeconds + 1e-9)
            let periods = value / duration
            XCTAssertEqual(periods, periods.rounded(), accuracy: 1e-6, "\(duration) s")
        }
    }

    func testPixelBufferHasTheRequestedSizeAndNoTransparency() throws {
        let size = CGSize(width: 64, height: 36)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(CGRect(x: 0, y: 0, width: 8, height: 8))
        let transparent = try XCTUnwrap(context.makeImage())
        let buffer = try LockScreenSpineRenderer.pixelBuffer(from: transparent, size: size)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 64)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 36)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(base[3], 255, "Alpha is opaque")
        XCTAssertEqual([base[0], base[1], base[2]], [0, 0, 0], "A transparent frame becomes black")
    }

    /// Renders a real character. Paths come from `SPINE42_SKELETON` and `SPINE42_ATLAS`, the animation from the
    /// optional `SPINE42_ANIMATION`; skipped without the paths.
    func testRendersALoopOfARealCharacter() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"] else {
            throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("loop.mov")
        let poster = directory.appendingPathComponent("poster.png")

        let job = LockScreenSpineJob(fingerprint: "test", animationDuration: 1) {
            let runtime = try await Spine42RuntimeAdapter().makeView(
                atlasURL: URL(fileURLWithPath: atlas), skeletonURL: URL(fileURLWithPath: skeleton),
                placement: SpinePlacement(), viewportSize: CGSize(width: 1280, height: 800),
                animation: environment["SPINE42_ANIMATION"] ?? ""
            )
            return runtime.view
        }
        let progress = Locked<[Double]>([])
        let size = try await LockScreenSpineRenderer.render(job, to: output, thumbnail: poster) { value in
            progress.withValue { $0.append(value) }
        }

        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let natural = try await track.load(.naturalSize)
        XCTAssertEqual(natural, size)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, LockScreenSpineRenderer.minimumLoopSeconds, accuracy: 0.2)
        XCTAssertGreaterThan(try Data(contentsOf: poster).count, 0)
        if let keep = environment["LOCKSCREEN_KEEP_DIR"] {
            let folder = URL(fileURLWithPath: keep, isDirectory: true)
            try? FileManager.default.copyItem(at: poster, to: folder.appendingPathComponent("poster.png"))
            try? FileManager.default.copyItem(at: output, to: folder.appendingPathComponent("loop.mov"))
        }
        XCTAssertGreaterThan(progress.withValue { $0.last } ?? 0, 0.9)

        // The first and a later frame must differ, or the character was not animated.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 320, height: 320)
        let first = try await generator.image(at: .zero).image
        let later = try await generator.image(at: CMTime(seconds: 1.5, preferredTimescale: 600)).image
        XCTAssertNotEqual(Self.bytes(of: first), Self.bytes(of: later))
    }

    private static func bytes(of image: CGImage) -> Data {
        (image.dataProvider?.data as Data?) ?? Data()
    }
}
