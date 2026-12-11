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

    /// The most recently rendered Metal frame without overlays, or nil when none is available yet.
    /// A background layer, when present, is drawn first and the character is composited over it.
    static func frameImage(from view: NSView) -> CGImage? {
        view.layoutSubtreeIfNeeded()
        let metal = metalViews(in: view)
        let images = metal.compactMap { metalView -> CGImage? in
            if let spineView = metalView as? Spine.SpineUIView {
                return spineView.captureCurrentFrameImage()
            } else if let spineView = metalView as? SpineiOS.SpineUIView {
                return spineView.captureCurrentFrameImage()
            }
            return nil
        }
        // Every layer must have rendered; a missing background would otherwise be saved as a finished frame.
        guard images.count == metal.count, let top = images.last else { return nil }
        guard images.count > 1, let context = CGContext(
            data: nil,
            width: top.width,
            height: top.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return top }
        let rect = CGRect(x: 0, y: 0, width: top.width, height: top.height)
        for image in images { context.draw(image, in: rect) }
        return context.makeImage() ?? top
    }

    /// Hosts a view in a borderless window far outside the visible screens so that Metal keeps rendering it.
    static func hostOffscreen(_ view: NSView, size: CGSize) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setFrameOrigin(CGPoint(x: -30000, y: 0))
        window.orderFront(nil)
        return window
    }

    static func export(view: NSView, to url: URL) throws {
        guard !metalViews(in: view).isEmpty else {
            throw CaptureError.viewNotReady
        }
        guard let image = frameImage(from: view) else {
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

    /// Metal views in drawing order, bottom first.
    private static func metalViews(in view: NSView) -> [MTKView] {
        if let metalView = view as? MTKView { return [metalView] }
        return view.subviews.flatMap { metalViews(in: $0) }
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
