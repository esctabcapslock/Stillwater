@preconcurrency import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Re-encodes a video as 10-bit HEVC in a QuickTime file, the form the system wallpaper service plays on the
/// lock screen, and writes a poster frame next to it.
enum LockScreenTranscoder {
    enum Failure: LocalizedError {
        case noVideoTrack
        case encoder(OSStatus)
        case reader(String)
        case writer(String)

        var errorDescription: String? {
            switch self {
            case .noVideoTrack: "The file has no video track."
            case let .encoder(status): "The HEVC encoder failed (error \(status))."
            case let .reader(message): "Could not read the video: \(message)"
            case let .writer(message): "Could not write the video: \(message)"
            }
        }
    }

    /// Longest edge of the output in pixels; smaller sources are never scaled up.
    static let maxLongEdge = 3840.0
    /// Frame rate cap. The lock screen is reported to play at about 24 fps, so more frames only cost space.
    static let maxFrameRate = 30.0

    /// Properties of the encoded stream, derived from the source.
    struct Plan: Equatable {
        let size: CGSize
        let frameRate: Double
        let bitRate: Int

        init(sourceSize: CGSize, sourceFrameRate: Double) {
            let scale = min(1, LockScreenTranscoder.maxLongEdge / max(sourceSize.width, sourceSize.height))
            size = CGSize(
                width: max(2, (sourceSize.width * scale / 2).rounded() * 2),
                height: max(2, (sourceSize.height * scale / 2).rounded() * 2)
            )
            frameRate = min(sourceFrameRate > 0 ? sourceFrameRate : 30, LockScreenTranscoder.maxFrameRate)
            bitRate = max(1_000_000, Int(size.width * size.height * frameRate * 0.05))
        }
    }

    /// Encodes `source` to `output` and writes the first frame to `thumbnail` as PNG. `progress` receives the
    /// finished fraction (0 to 1) from a background thread. Returns the pixel size of the encoded video.
    @discardableResult
    static func transcode(
        source: URL, to output: URL, thumbnail: URL, progress: @escaping LockScreenProgress = { _ in }
    ) async throws -> CGSize {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideoTrack }
        let (naturalSize, transform, frameRate, duration) = try await (
            track.load(.naturalSize), track.load(.preferredTransform),
            track.load(.nominalFrameRate), asset.load(.duration)
        )
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let plan = Plan(sourceSize: oriented.size.absolute, sourceFrameRate: Double(frameRate))
        let scale = plan.size.width / oriented.width.magnitude
        let placement = transform
            .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))

        try? FileManager.default.removeItem(at: output)
        let cancelled = Locked(false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        try encode(
                            Job(
                                asset: asset, track: track, placement: placement, duration: duration,
                                plan: plan, output: output, progress: progress
                            ),
                            cancelled: cancelled
                        )
                        continuation.resume()
                    } catch {
                        try? FileManager.default.removeItem(at: output)
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelled.withValue { $0 = true }
        }
        try await writePoster(of: asset, to: thumbnail)
        return plan.size
    }

    // MARK: - Encoding

    /// Everything the blocking encode needs from the async preparation.
    private struct Job {
        let asset: AVAsset
        let track: AVAssetTrack
        let placement: CGAffineTransform
        let duration: CMTime
        let plan: Plan
        let output: URL
        let progress: LockScreenProgress
    }

    private static func makeReader(_ job: Job) throws -> (AVAssetReader, AVAssetReaderVideoCompositionOutput) {
        let composition = AVMutableVideoComposition()
        composition.renderSize = job.plan.size
        composition.frameDuration = frameDuration(job.plan)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: job.duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: job.track)
        layer.setTransform(job.placement, at: .zero)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]

        let reader = try AVAssetReader(asset: job.asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [job.track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ])
        output.videoComposition = composition
        guard reader.canAdd(output) else { throw Failure.reader("the video cannot be decoded") }
        reader.add(output)
        guard reader.startReading() else { throw Failure.reader(reader.error?.localizedDescription ?? "unknown") }
        return (reader, output)
    }

    private static func frameDuration(_ plan: Plan) -> CMTime {
        CMTime(seconds: 1 / plan.frameRate, preferredTimescale: 6000)
    }

    private static func encode(_ job: Job, cancelled: Locked<Bool>) throws {
        let (reader, readerOutput) = try makeReader(job)
        let encoder = try LockScreenEncoder(plan: job.plan, output: job.output, cancelled: cancelled)
        let total = job.duration.seconds
        var reportedPercent = -1

        while let frame = readerOutput.copyNextSampleBuffer() {
            guard let pixels = CMSampleBufferGetImageBuffer(frame) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(frame)
            do {
                try encoder.push(pixels, at: time)
            } catch {
                encoder.abort()
                throw error
            }
            let percent = total > 0 ? Int(min(1, time.seconds / total) * 100) : 0
            if percent != reportedPercent {
                reportedPercent = percent
                job.progress(Double(percent) / 100)
            }
        }
        if reader.status == .failed { throw Failure.reader(reader.error?.localizedDescription ?? "unknown") }
        try encoder.finish()
    }

    // MARK: - Poster frame

    private static func writePoster(of asset: AVAsset, to url: URL) async throws {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let image = try await generator.image(at: .zero).image
        try writePoster(image: image, to: url)
    }

    /// Writes `image` as a PNG poster, replacing any file at `url`.
    static func writePoster(image: CGImage, to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ) else { throw Failure.writer("the poster image cannot be created") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.writer("the poster image failed") }
    }
}

private extension CGSize {
    var absolute: CGSize { CGSize(width: width.magnitude, height: height.magnitude) }
}
