import AppKit
import MetalKit
import Spine
import SpineiOS

@MainActor
enum SpinePreviewCapture {
    enum CaptureError: LocalizedError {
        case viewNotReady
        case metalFrameUnavailable
        case imageEncodingFailed

        var errorDescription: String? {
            switch self {
            case .viewNotReady:
                String(localized: "The Spine preview is not ready to capture.")
            case .metalFrameUnavailable:
                String(localized: "The Spine preview has not produced a readable Metal frame.")
            case .imageEncodingFailed:
                String(localized: "The preview could not be encoded as PNG.")
            }
        }
    }

    static func export(view: NSView, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let metalView = findMetalView(in: view) else {
            throw CaptureError.viewNotReady
        }
        let image: CGImage? = if let spineView = metalView as? Spine.SpineUIView {
            spineView.captureCurrentFrameImage()
        } else if let spineView = metalView as? SpineiOS.SpineUIView {
            spineView.captureCurrentFrameImage()
        } else {
            nil
        }
        guard let image else {
            throw CaptureError.metalFrameUnavailable
        }

        let presentation = (view as? SpineInteractionHostView)?.capturePresentation
            ?? SpineCapturePresentation(scale: 1, offsetX: 0, offsetY: 0)
        let output = try composite(image: image, overlay: view, presentation: presentation)
        guard let data = output.representation(using: .png, properties: [:]) else {
            throw CaptureError.imageEncodingFailed
        }
        try data.write(to: url, options: .atomic)
    }

    private static func findMetalView(in view: NSView) -> MTKView? {
        if let metalView = view as? MTKView { return metalView }
        for child in view.subviews {
            if let metalView = findMetalView(in: child) { return metalView }
        }
        return nil
    }

    private static func composite(
        image: CGImage,
        overlay: NSView,
        presentation: SpineCapturePresentation
    ) throws -> NSBitmapImageRep {
        let overlayBounds = overlay.bounds.integral
        guard !overlayBounds.isEmpty,
              let overlayBitmap = overlay.bitmapImageRepForCachingDisplay(in: overlayBounds)
        else {
            throw CaptureError.viewNotReady
        }
        overlay.cacheDisplay(in: overlayBounds, to: overlayBitmap)

        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: image.width,
            pixelsHigh: image.height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: output) else {
            throw CaptureError.imageEncodingFailed
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let destination = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        NSColor.clear.setFill()
        destination.fill()
        let pixelScaleX = destination.width / max(1, overlay.bounds.width)
        let pixelScaleY = destination.height / max(1, overlay.bounds.height)
        context.cgContext.saveGState()
        context.cgContext.translateBy(
            x: destination.midX + presentation.offsetX * pixelScaleX,
            y: destination.midY - presentation.offsetY * pixelScaleY
        )
        context.cgContext.scaleBy(x: presentation.scale, y: presentation.scale)
        context.cgContext.translateBy(x: -destination.midX, y: -destination.midY)
        context.cgContext.draw(image, in: destination)
        context.cgContext.restoreGState()
        if let overlayImage = overlayBitmap.cgImage {
            context.cgContext.draw(overlayImage, in: destination)
        }
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return output
    }
}
