import AppKit
import CoreMedia
import CoreVideo
import StillwaterSpineMetal

/// What it takes to turn a Spine wallpaper into a looping lock screen video.
struct LockScreenSpineJob {
    /// Describes everything that changes the picture, so an unchanged wallpaper is not encoded again.
    let fingerprint: String
    /// Length of the selected animation in seconds; 0 when unknown.
    let animationDuration: Double
    /// Builds a fresh, unattached view of the character. Called once per render.
    let makeView: @MainActor () async throws -> NSView
}

/// Plays a Spine wallpaper offscreen at a fixed time step and encodes one loop of it.
@MainActor
enum LockScreenSpineRenderer {
    enum Failure: LocalizedError {
        case viewNotReady
        case frameUnavailable

        var errorDescription: String? {
            switch self {
            case .viewNotReady: String(localized: "The Spine view did not produce a frame.")
            case .frameUnavailable: String(localized: "A Spine frame could not be read back.")
            }
        }
    }

    /// Short animations are repeated up to this length so the file is not a few frames long.
    static let minimumLoopSeconds = 4.0
    /// Longer loops cost more space and time. An animation longer than this is cut, which shows as a jump.
    static let maximumLoopSeconds = 30.0
    /// Time played before recording so physics and crossfades have settled.
    static let warmUpSeconds = 1.0

    /// A whole number of animation periods inside the allowed range, so the video repeats without a jump.
    static func loopLength(animationDuration: Double) -> Double {
        guard animationDuration > 0.05 else { return minimumLoopSeconds }
        guard animationDuration < maximumLoopSeconds else { return maximumLoopSeconds }
        let wanted = max(1, (minimumLoopSeconds / animationDuration).rounded(.up))
        let allowed = (maximumLoopSeconds / animationDuration).rounded(.down)
        return min(wanted, allowed) * animationDuration
    }

    /// The main screen's size in pixels, which is the size the lock screen video is made for.
    static func screenPixelSize() -> CGSize {
        let screen = NSScreen.main
        let points = screen?.frame.size ?? CGSize(width: 1920, height: 1080)
        let scale = screen?.backingScaleFactor ?? 1
        return CGSize(width: points.width * scale, height: points.height * scale)
    }

    /// Renders one loop of `job` to `output` and a poster to `thumbnail`. Returns the video's pixel size.
    static func render(
        _ job: LockScreenSpineJob, to output: URL, thumbnail: URL, progress: @escaping LockScreenProgress
    ) async throws -> CGSize {
        let plan = LockScreenTranscoder.Plan(sourceSize: screenPixelSize(), sourceFrameRate: 30)
        let view = try await job.makeView()
        let window = SpinePreviewCapture.hostOffscreen(view, size: plan.size)
        defer {
            window.contentView = nil
            window.close()
        }
        let scale = window.backingScaleFactor
        window.setContentSize(CGSize(width: plan.size.width / scale, height: plan.size.height / scale))
        view.layoutSubtreeIfNeeded()

        let metalViews = SpinePreviewCapture.metalViews(in: view).compactMap { $0 as? SpineMetalView }
        try await waitUntilDrawn(metalViews)
        // From here on, time moves only when this loop says so.
        for metal in metalViews { metal.isRunning = false }

        let fps = plan.frameRate
        let step = Float(1 / fps)
        let warmUp = Int((warmUpSeconds * fps).rounded())
        let frames = max(1, Int((loopLength(animationDuration: job.animationDuration) * fps).rounded()))
        let cancelled = Locked(false)
        let encoder = try LockScreenEncoder(plan: plan, output: output, cancelled: cancelled)
        var reportedPercent = -1
        do {
            for index in 0 ..< warmUp + frames {
                try Task.checkCancellation()
                for metal in metalViews { metal.controller.prepareFrame(delta: step, viewSize: metal.bounds.size) }
                if index >= warmUp {
                    guard let image = SpinePreviewCapture.frameImage(from: view) else { throw Failure.frameUnavailable }
                    let recorded = index - warmUp
                    if recorded == 0 { try LockScreenTranscoder.writePoster(image: posterImage(image), to: thumbnail) }
                    let pixels = try pixelBuffer(from: image, size: plan.size)
                    try encoder.push(pixels, at: CMTime(value: Int64(recorded), timescale: Int32(fps)))
                    let percent = recorded * 100 / frames
                    if percent != reportedPercent {
                        reportedPercent = percent
                        progress(Double(percent) / 100)
                    }
                }
                for metal in metalViews { metal.controller.finishFrame() }
                if index % 4 == 0 { await Task.yield() }
            }
            try encoder.finish()
        } catch {
            cancelled.withValue { $0 = true }
            encoder.abort()
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        return plan.size
    }

    private static func waitUntilDrawn(_ views: [SpineMetalView]) async throws {
        for _ in 0 ..< 100 {
            if !views.isEmpty, views.allSatisfy(\.hasDrawnFrame) { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw Failure.viewNotReady
    }

    /// The frame on black, scaled down for the poster; the poster has no transparency.
    private static func posterImage(_ image: CGImage) -> CGImage {
        let longEdge = 640.0
        let scale = min(1, longEdge / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// The frame drawn over black into a BGRA buffer of exactly `size`; the lock screen has no transparency.
    static func pixelBuffer(from image: CGImage, size: CGSize) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()]
        let created = CVPixelBufferCreate(
            nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer
        )
        guard created == kCVReturnSuccess, let buffer else { throw Failure.frameUnavailable }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { throw Failure.frameUnavailable }
        let rect = CGRect(origin: .zero, size: size)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        return buffer
    }
}
