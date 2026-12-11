@preconcurrency import AVFoundation
import Foundation
import VideoToolbox

/// Lock-protected box shared between the encoder callback and the thread that feeds it.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) { self.value = value }

    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// Writes frames pushed one at a time as a 10-bit HEVC QuickTime file with two temporal layers, the way the
/// system's own aerial videos are laid out. Frames in other pixel formats are converted first.
final class LockScreenEncoder {
    typealias Failure = LockScreenTranscoder.Failure

    private static let encoderFormat = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange

    private let session: VTCompressionSession
    private let writer: AVAssetWriter
    private let frameDuration: CMTime
    private let size: CGSize
    private let cancelled: Locked<Bool>
    private let pending = Locked<[CMSampleBuffer]>([])
    private let encodeError = Locked<OSStatus>(noErr)
    private var input: AVAssetWriterInput?
    private var transfer: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?

    init(plan: LockScreenTranscoder.Plan, output: URL, cancelled: Locked<Bool>) throws {
        session = try Self.makeSession(plan: plan)
        writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        frameDuration = CMTime(seconds: 1 / plan.frameRate, preferredTimescale: 6000)
        size = plan.size
        self.cancelled = cancelled
    }

    deinit {
        VTCompressionSessionInvalidate(session)
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
    }

    /// Encodes one frame shown at `time`. Frames must arrive in presentation order.
    func push(_ pixels: CVPixelBuffer, at time: CMTime) throws {
        if cancelled.withValue({ $0 }) { throw CancellationError() }
        let source = try converted(pixels)
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: source, presentationTimeStamp: time,
            duration: frameDuration, frameProperties: nil, infoFlagsOut: nil
        ) { [pending, encodeError] status, _, sample in
            if status != noErr {
                encodeError.withValue { $0 = status }
            } else if let sample {
                pending.withValue { $0.append(sample) }
            }
        }
        guard status == noErr else { throw Failure.encoder(status) }
        try drain()
    }

    /// Flushes the encoder and closes the file.
    func finish() throws {
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        try drain()
        guard let input else { throw Failure.reader("the video has no frames") }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        guard writer.status == .completed else { throw Failure.writer(writer.error?.localizedDescription ?? "") }
    }

    /// Stops writing; the partial file is left for the caller to delete.
    func abort() {
        if writer.status == .writing { writer.cancelWriting() }
    }

    // MARK: - Writing

    /// Writes the frames the encoder has produced so far. The writer starts with the first one, because the
    /// stream description is only known then.
    private func drain() throws {
        let failed = encodeError.withValue { $0 }
        if failed != noErr { throw Failure.encoder(failed) }
        let batch = pending.withValue { samples -> [CMSampleBuffer] in
            defer { samples.removeAll() }
            return samples
        }
        for sample in batch {
            let target = try input ?? start(with: sample)
            while !target.isReadyForMoreMediaData {
                if cancelled.withValue({ $0 }) { throw CancellationError() }
                if writer.status == .failed { throw Failure.writer(writer.error?.localizedDescription ?? "") }
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard target.append(sample) else { throw Failure.writer(writer.error?.localizedDescription ?? "") }
        }
    }

    private func start(with sample: CMSampleBuffer) throws -> AVAssetWriterInput {
        let created = AVAssetWriterInput(
            mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sample)
        )
        created.expectsMediaDataInRealTime = false
        guard writer.canAdd(created) else { throw Failure.writer("the stream cannot be written") }
        writer.add(created)
        guard writer.startWriting() else { throw Failure.writer(writer.error?.localizedDescription ?? "") }
        writer.startSession(atSourceTime: .zero)
        input = created
        return created
    }

    // MARK: - Pixel format

    private func converted(_ pixels: CVPixelBuffer) throws -> CVPixelBuffer {
        if CVPixelBufferGetPixelFormatType(pixels) == Self.encoderFormat { return pixels }
        if transfer == nil {
            var created: VTPixelTransferSession?
            let status = VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &created)
            guard status == noErr, let created else { throw Failure.encoder(status) }
            transfer = created
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: Self.encoderFormat,
                kCVPixelBufferWidthKey: Int(size.width),
                kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        guard let transfer, let pool else { throw Failure.encoder(kVTParameterErr) }
        var target: CVPixelBuffer?
        let allocated = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target)
        guard allocated == kCVReturnSuccess, let target else { throw Failure.encoder(OSStatus(allocated)) }
        let status = VTPixelTransferSessionTransferImage(transfer, from: pixels, to: target)
        guard status == noErr else { throw Failure.encoder(status) }
        // Tag the converted frame the same way the encoder tags the stream.
        let tags: [(CFString, CFString)] = [
            (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
            (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
            (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        ]
        for (key, value) in tags { CVBufferSetAttachment(target, key, value, .shouldPropagate) }
        return target
    }

    // MARK: - Encoder session

    private static func makeSession(plan: LockScreenTranscoder.Plan) throws -> VTCompressionSession {
        var session: VTCompressionSession?
        let specification = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
        let created = VTCompressionSessionCreate(
            allocator: nil, width: Int32(plan.size.width), height: Int32(plan.size.height),
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &session
        )
        guard created == noErr, let session else { throw Failure.encoder(created) }
        let profile = VTSessionSetProperty(
            session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main10_AutoLevel
        )
        guard profile == noErr else { throw Failure.encoder(profile) }
        let properties: [(CFString, CFTypeRef)] = [
            (kVTCompressionPropertyKey_RealTime, kCFBooleanFalse),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue),
            (kVTCompressionPropertyKey_AverageBitRate, plan.bitRate as CFNumber),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, Int(plan.frameRate * 2) as CFNumber),
            (kVTCompressionPropertyKey_BaseLayerFrameRate, Float(plan.frameRate / 2) as CFNumber),
            (kVTCompressionPropertyKey_ColorPrimaries, kCMFormatDescriptionColorPrimaries_ITU_R_709_2),
            (kVTCompressionPropertyKey_TransferFunction, kCMFormatDescriptionTransferFunction_ITU_R_709_2),
            (kVTCompressionPropertyKey_YCbCrMatrix, kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2)
        ]
        for (key, value) in properties {
            VTSessionSetProperty(session, key: key, value: value)
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }
}
