import CoreGraphics
import Metal

/// How a batch is combined with what is already drawn.
public enum SpineBlend: Sendable {
    case normal
    case additive
    case multiply
    case screen
}

/// One draw call worth of triangles, read in place from a runtime's own buffers.
///
/// Per vertex: two floats of position in skeleton coordinates (y down), two floats of texture coordinates,
/// and one 32-bit color packed as 0xAARRGGBB with straight alpha. Indices are 16-bit and local to the batch.
public struct SpineDrawBatch {
    public var page: Int
    public var blend: SpineBlend
    public var vertexCount: Int
    public var indexCount: Int
    public var positions: UnsafeRawPointer?
    public var uvs: UnsafeRawPointer?
    public var colors: UnsafeRawPointer?
    public var indices: UnsafeRawPointer?

    public init(
        page: Int,
        blend: SpineBlend,
        vertexCount: Int,
        indexCount: Int,
        positions: UnsafeRawPointer?,
        uvs: UnsafeRawPointer?,
        colors: UnsafeRawPointer?,
        indices: UnsafeRawPointer?
    ) {
        self.page = page
        self.blend = blend
        self.vertexCount = vertexCount
        self.indexCount = indexCount
        self.positions = positions
        self.uvs = uvs
        self.colors = colors
        self.indices = indices
    }
}

/// Something that can produce the batches of its current pose.
public protocol SpineFrameSource: AnyObject {
    /// Page textures holding premultiplied alpha, indexed by ``SpineDrawBatch/page``.
    var pageTextures: [MTLTexture] { get }
    /// Builds the batches of the current pose and hands them to `body`.
    /// The pointers inside are valid only during the call.
    func withDrawBatches(_ body: ([SpineDrawBatch]) throws -> Void) rethrows
}

/// Advances a skeleton for a view, frame by frame.
@MainActor
public protocol SpineFrameDriver: AnyObject {
    var frameSource: SpineFrameSource { get }
    var blendSpace: SpineBlendSpace { get }
    /// The skeleton-space rectangle the view shows, fitted and centered; see ``SpineCameraFit``.
    var visibleRegion: CGRect { get set }
    /// Size of the view in points, as of the last frame.
    var viewSize: CGSize { get }
    /// Everything that happens before drawing: animation, physics, world transforms and their phase handlers.
    func prepareFrame(delta: Float, viewSize: CGSize)
    /// Runs after the frame was submitted.
    func finishFrame()
}

public extension SpineFrameDriver {
    /// Converts a point measured from the view's top-left corner into skeleton coordinates.
    func skeletonPoint(fromView point: CGPoint) -> CGPoint {
        SpineCameraFit(camera: visibleRegion, viewSize: viewSize).skeletonPoint(fromView: point)
    }

    /// Converts a skeleton point into a point measured from the view's top-left corner.
    func viewPoint(fromSkeleton point: CGPoint) -> CGPoint {
        SpineCameraFit(camera: visibleRegion, viewSize: viewSize).viewPoint(fromSkeleton: point)
    }
}

/// How colors are blended on screen.
public enum SpineBlendSpace: Sendable {
    /// Textures are decoded from sRGB and the drawable encodes back to sRGB, so blending happens in linear light.
    case linear
    /// Stored values are blended as they are, in gamma-encoded space.
    case gamma

    public var texturePixelFormat: MTLPixelFormat {
        self == .linear ? .rgba8Unorm_srgb : .rgba8Unorm
    }

    public var drawablePixelFormat: MTLPixelFormat {
        self == .linear ? .bgra8Unorm_srgb : .bgra8Unorm
    }
}
