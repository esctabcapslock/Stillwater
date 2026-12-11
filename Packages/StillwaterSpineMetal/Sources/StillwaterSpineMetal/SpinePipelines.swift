import Metal

/// Buffer slots used by the vertex stage.
enum VertexSlot {
    static let positions = 0
    static let uvs = 1
    static let colors = 2
    static let uniforms = 3
}

/// One render pipeline per blend mode, built for a target pixel format and sample count.
///
/// Every source color is premultiplied, so the factors below are the premultiplied forms of each mode.
struct SpinePipelines {
    let pixelFormat: MTLPixelFormat
    let sampleCount: Int
    private let states: [SpineBlend: MTLRenderPipelineState]

    init(device: MTLDevice, library: MTLLibrary, pixelFormat: MTLPixelFormat, sampleCount: Int) throws {
        self.pixelFormat = pixelFormat
        self.sampleCount = sampleCount
        let modes: [SpineBlend] = [.normal, .additive, .multiply, .screen]
        var states: [SpineBlend: MTLRenderPipelineState] = [:]
        for mode in modes {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Spine blend \(mode)"
            descriptor.vertexFunction = library.makeFunction(name: SpineShaderSource.vertexFunction)
            descriptor.fragmentFunction = library.makeFunction(name: SpineShaderSource.fragmentFunction)
            descriptor.vertexDescriptor = Self.vertexLayout()
            descriptor.rasterSampleCount = sampleCount
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            Self.configureBlending(attachment, mode: mode)
            states[mode] = try device.makeRenderPipelineState(descriptor: descriptor)
        }
        self.states = states
    }

    func state(for mode: SpineBlend) -> MTLRenderPipelineState? {
        states[mode]
    }

    /// Positions, UVs and colors each come from their own buffer, copied as the core lays them out.
    private static func vertexLayout() -> MTLVertexDescriptor {
        let layout = MTLVertexDescriptor()
        struct Attribute {
            var format: MTLVertexFormat
            var slot: Int
            var stride: Int
        }
        let attributes = [
            Attribute(format: .float2, slot: VertexSlot.positions, stride: 8),
            Attribute(format: .float2, slot: VertexSlot.uvs, stride: 8),
            // Colors are packed as 0xAARRGGBB, which is B, G, R, A in little-endian memory.
            Attribute(format: .uchar4Normalized_bgra, slot: VertexSlot.colors, stride: 4)
        ]
        for (index, attribute) in attributes.enumerated() {
            layout.attributes[index].format = attribute.format
            layout.attributes[index].bufferIndex = attribute.slot
            layout.attributes[index].offset = 0
            layout.layouts[attribute.slot].stride = attribute.stride
            layout.layouts[attribute.slot].stepFunction = .perVertex
        }
        return layout
    }

    private static func configureBlending(
        _ attachment: MTLRenderPipelineColorAttachmentDescriptor,
        mode: SpineBlend
    ) {
        attachment.isBlendingEnabled = true
        attachment.rgbBlendOperation = .add
        attachment.alphaBlendOperation = .add
        // Coverage accumulates the same way in every mode except additive.
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        switch mode {
        case .additive:
            // Linear dodge: light is added. Its alpha is added too, so on a transparent window the glow keeps
            // its strength when the window is composited over the desktop.
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .one
        case .multiply:
            attachment.sourceRGBBlendFactor = .destinationColor
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        case .screen:
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceColor
        case .normal:
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        }
    }
}
