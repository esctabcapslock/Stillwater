import AVFoundation
@testable import Stillwater
import XCTest

private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    func add(_ value: Double) {
        lock.lock()
        stored.append(value)
        lock.unlock()
    }

    var values: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

final class LockScreenTranscoderTests: XCTestCase {
    func testPlanCapsTheLongEdgeAndFrameRateAndKeepsEvenSizes() {
        let large = LockScreenTranscoder.Plan(sourceSize: CGSize(width: 7680, height: 4320), sourceFrameRate: 60)
        XCTAssertEqual(large.size, CGSize(width: 3840, height: 2160))
        XCTAssertEqual(large.frameRate, 30)

        let small = LockScreenTranscoder.Plan(sourceSize: CGSize(width: 641, height: 359), sourceFrameRate: 24)
        XCTAssertEqual(small.size.width.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(small.size.height.truncatingRemainder(dividingBy: 2), 0)
        XCTAssertEqual(small.frameRate, 24)
        XCTAssertGreaterThanOrEqual(small.bitRate, 1_000_000)
    }

    func testTranscodeProducesTenBitHEVCAndAPoster() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = directory.appendingPathComponent("source.mov")
        try await Self.writeSyntheticVideo(to: source, width: 320, height: 180, frames: 30)
        let output = directory.appendingPathComponent("out.mov")
        let poster = directory.appendingPathComponent("poster.png")
        let reported = ProgressLog()
        let encodedSize = try await LockScreenTranscoder.transcode(source: source, to: output, thumbnail: poster) {
            reported.add($0)
        }
        XCTAssertEqual(encodedSize, CGSize(width: 320, height: 180))
        let fractions = reported.values
        XCTAssertFalse(fractions.isEmpty)
        XCTAssertEqual(fractions, fractions.sorted(), "Progress never goes backwards")
        XCTAssertGreaterThan(fractions.last ?? 0, 0.9)

        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let descriptions = try await track.load(.formatDescriptions)
        let description = try XCTUnwrap(descriptions.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(description), kCMVideoCodecType_HEVC)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 320, height: 180))
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 1, accuracy: 0.2)
        XCTAssertGreaterThan(try Data(contentsOf: poster).count, 0)

        // The stream must be 10-bit; the bit depth is stored in the format description extensions.
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any]
        XCTAssertEqual(extensions?["BitsPerComponent"] as? Int, 10)
    }

    private static func writeSyntheticVideo(to url: URL, width: Int, height: Int, frames: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            if let base = CVPixelBufferGetBaseAddress(pixels) {
                memset(base, Int32(index * 8 % 256), CVPixelBufferGetBytesPerRow(pixels) * height)
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(index), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
