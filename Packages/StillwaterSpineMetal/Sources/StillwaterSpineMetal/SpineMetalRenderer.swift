import Foundation
import Metal
import simd

/// Draws the batches of a frame source.
///
/// Vertex data is copied into a small ring of buffers so the CPU can fill the next frame while the GPU
/// still reads the previous ones.
final class SpineMetalRenderer {
    private static let framesInFlight = 3

    let device: MTLDevice
    private let library: MTLLibrary
    private let sampler: MTLSamplerState
    private var pipelines: SpinePipelines?
    private var buffers: [MTLBuffer?]
    private var nextBuffer = 0
    private let inFlight = DispatchSemaphore(value: framesInFlight)

    init(device: MTLDevice) throws {
        self.device = device
        library = try device.makeLibrary(source: SpineShaderSource.code, options: nil)
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            throw SpineGraphicsError.samplerUnavailable
        }
        self.sampler = sampler
        buffers = Array(repeating: nil, count: Self.framesInFlight)
    }

    /// Encodes the current pose of `source` into `pass`. Waits when every buffer of the ring is still in use.
    func encode(
        _ source: SpineFrameSource,
        transform: simd_float4x4,
        pass: MTLRenderPassDescriptor,
        target: (pixelFormat: MTLPixelFormat, sampleCount: Int),
        commandBuffer: MTLCommandBuffer
    ) throws {
        let pipelines = try pipelines(for: target.pixelFormat, sampleCount: target.sampleCount)
        inFlight.wait()
        let semaphore = inFlight
        commandBuffer.addCompletedHandler { _ in semaphore.signal() }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }
        var ranges: [SpineBatchRange] = []
        var vertexBuffer: MTLBuffer?
        source.withDrawBatches { batches in
            guard !batches.isEmpty,
                  let buffer = buffer(minimumLength: SpineBatchPacking.byteLength(of: batches))
            else { return }
            ranges = SpineBatchPacking.copy(batches, into: buffer)
            vertexBuffer = buffer
        }
        guard let buffer = vertexBuffer else { return }
        var uniforms = DrawUniforms(transform: transform, linearTint: target.pixelFormat.encodesSRGB ? 1 : 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<DrawUniforms>.stride, index: VertexSlot.uniforms)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.setCullMode(.none)
        let pages = source.pageTextures
        for range in ranges {
            guard pages.indices.contains(range.page), let state = pipelines.state(for: range.blend) else { continue }
            encoder.setRenderPipelineState(state)
            encoder.setFragmentTexture(pages[range.page], index: 0)
            var pageUniforms = PageUniforms(straightAlpha: pages[range.page].holdsStraightAlpha ? 1 : 0)
            encoder.setFragmentBytes(&pageUniforms, length: MemoryLayout<PageUniforms>.stride, index: 0)
            encoder.setVertexBuffer(buffer, offset: range.positionOffset, index: VertexSlot.positions)
            encoder.setVertexBuffer(buffer, offset: range.uvOffset, index: VertexSlot.uvs)
            encoder.setVertexBuffer(buffer, offset: range.colorOffset, index: VertexSlot.colors)
            encoder.drawIndexedPrimitives(
                type: .triangle,
                indexCount: range.indexCount,
                indexType: .uint16,
                indexBuffer: buffer,
                indexBufferOffset: range.indexOffset
            )
        }
    }

    private func pipelines(for pixelFormat: MTLPixelFormat, sampleCount: Int) throws -> SpinePipelines {
        if let pipelines, pipelines.pixelFormat == pixelFormat, pipelines.sampleCount == sampleCount {
            return pipelines
        }
        let built = try SpinePipelines(
            device: device,
            library: library,
            pixelFormat: pixelFormat,
            sampleCount: sampleCount
        )
        pipelines = built
        return built
    }

    private func buffer(minimumLength length: Int) -> MTLBuffer? {
        let slot = nextBuffer
        nextBuffer = (nextBuffer + 1) % Self.framesInFlight
        if let existing = buffers[slot], existing.length >= length { return existing }
        // Grow with headroom so a slowly growing pose does not reallocate every frame.
        let size = max(64 * 1024, length + length / 2)
        let created = device.makeBuffer(length: size, options: .storageModeShared)
        created?.label = "Spine vertices \(slot)"
        buffers[slot] = created
        return created
    }
}

extension MTLPixelFormat {
    var encodesSRGB: Bool {
        switch self {
        case .bgra8Unorm_srgb, .rgba8Unorm_srgb, .bgr10_xr_srgb, .bgra10_xr_srgb: true
        default: false
        }
    }
}
