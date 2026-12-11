import CoreGraphics
import Foundation
import Metal

public extension SpineMetalView {
    /// Renders the current pose, without advancing it, into an offscreen image the size of the drawable.
    /// Returns nil before the view has drawn its first frame or when the pixel format is not 8-bit BGRA.
    func captureFrameImage() -> CGImage? {
        let width = Int(drawableSize.width)
        let height = Int(drawableSize.height)
        guard hasDrawnFrame, width > 0, height > 0,
              [.bgra8Unorm, .bgra8Unorm_srgb].contains(colorPixelFormat),
              let target = makeCaptureTexture(width: width, height: height),
              let commandBuffer = commandQueue.makeCommandBuffer()
        else { return nil }
        let pass = MTLRenderPassDescriptor()
        let color = pass.colorAttachments[0]!
        color.loadAction = .clear
        color.clearColor = clearColor
        if sampleCount > 1 {
            guard let samples = makeCaptureTexture(width: width, height: height, sampleCount: sampleCount) else {
                return nil
            }
            color.texture = samples
            color.resolveTexture = target
            color.storeAction = .multisampleResolve
        } else {
            color.texture = target
            color.storeAction = .store
        }
        encode(into: pass, commandBuffer: commandBuffer)
        if target.storageMode == .managed, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return image(from: target)
    }

    private func makeCaptureTexture(width: Int, height: Int, sampleCount: Int = 1) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = .renderTarget
        if sampleCount > 1 {
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = sampleCount
            descriptor.storageMode = .private
        } else {
            descriptor.storageMode = .managed
        }
        return renderer.device.makeTexture(descriptor: descriptor)
    }

    /// The stored bytes are premultiplied BGRA, encoded as sRGB when the format is an sRGB one.
    private func image(from texture: MTLTexture) -> CGImage? {
        let bytesPerRow = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * texture.height)
        texture.getBytes(
            &bytes,
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height),
            mipmapLevel: 0
        )
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: texture.width,
            height: texture.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}
