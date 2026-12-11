import Foundation
import Metal

public enum SpineGraphicsError: LocalizedError {
    case noMetalDevice
    case samplerUnavailable
    case commandQueueUnavailable
    case pageImageUnreadable(URL)
    case textureCreationFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .noMetalDevice: "No Metal device is available."
        case .samplerUnavailable: "The texture sampler could not be created."
        case .commandQueueUnavailable: "The Metal command queue could not be created."
        case let .pageImageUnreadable(url): "Could not decode the atlas page \(url.lastPathComponent)."
        case let .textureCreationFailed(url): "Could not create a texture for \(url.lastPathComponent)."
        }
    }
}

/// Creates atlas page textures.
///
/// For gamma blending a page holds premultiplied alpha. For linear blending it holds straight alpha in an sRGB
/// texture, so sampling decodes the color itself, and the shader premultiplies the decoded value.
public enum SpinePageTexture {
    /// - Parameter storedPremultiplied: whether the atlas marks its pages as already premultiplied.
    public static func load(
        url: URL,
        storedPremultiplied: Bool,
        blendSpace: SpineBlendSpace,
        device: MTLDevice
    ) throws -> MTLTexture {
        let pixels = try PageImageDecoder.decode(
            url: url,
            storedPremultiplied: storedPremultiplied,
            alpha: blendSpace.pageAlpha
        )
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: blendSpace.texturePixelFormat,
            width: pixels.width,
            height: pixels.height,
            mipmapped: false
        )
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw SpineGraphicsError.textureCreationFailed(url)
        }
        pixels.bytes.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            texture.replace(
                region: MTLRegionMake2D(0, 0, pixels.width, pixels.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: pixels.bytesPerRow
            )
        }
        texture.label = url.lastPathComponent
        return texture
    }
}

extension SpineBlendSpace {
    var pageAlpha: PageAlpha {
        self == .linear ? .straight : .premultiplied
    }
}

extension MTLTexture {
    /// Linear-blending pages are sRGB textures that hold straight alpha; see ``SpinePageTexture``.
    var holdsStraightAlpha: Bool {
        pixelFormat.encodesSRGB
    }
}
