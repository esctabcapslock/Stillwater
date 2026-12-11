import Metal
import SpineC
import StillwaterSpineMetal

/// The linked list of draw batches returned by the 4.3 core for one render call, read as neutral batches.
///
/// The core's batches hold two floats of position and two of UV per vertex, one color per vertex packed as
/// 0xAARRGGBB with straight alpha, and 16-bit indices, which is the layout ``SpineDrawBatch`` expects.
/// They stay valid until the next render call on the same instance.
struct SpineBatchList {
    private var batches: [spine_render_command] = []

    init(first: spine_render_command?) {
        var current = first
        while let batch = current {
            batches.append(batch)
            current = spine_render_command_get_next(batch)
        }
    }

    var isEmpty: Bool { batches.isEmpty }
    var count: Int { batches.count }

    var vertexCount: Int {
        batches.reduce(0) { $0 + Int(spine_render_command_get_num_vertices($1)) }
    }

    var indexCount: Int {
        batches.reduce(0) { $0 + Int(spine_render_command_get_num_indices($1)) }
    }

    var drawBatches: [SpineDrawBatch] {
        batches.map { batch in
            SpineDrawBatch(
                // The atlas loader stores each page's index in place of a texture.
                page: Int(bitPattern: spine_render_command_get_texture(batch)),
                blend: Self.blend(spine_render_command_get_blend_mode(batch)),
                vertexCount: Int(spine_render_command_get_num_vertices(batch)),
                indexCount: Int(spine_render_command_get_num_indices(batch)),
                positions: UnsafeRawPointer(spine_render_command_get_positions(batch)),
                uvs: UnsafeRawPointer(spine_render_command_get_uvs(batch)),
                colors: UnsafeRawPointer(spine_render_command_get_colors(batch)),
                indices: UnsafeRawPointer(spine_render_command_get_indices(batch))
            )
        }
    }

    private static func blend(_ mode: spine_blend_mode) -> SpineBlend {
        switch mode {
        case SPINE_BLEND_MODE_ADDITIVE: .additive
        case SPINE_BLEND_MODE_MULTIPLY: .multiply
        case SPINE_BLEND_MODE_SCREEN: .screen
        default: .normal
        }
    }
}

extension SpineInstance: SpineFrameSource {
    public var pageTextures: [MTLTexture] { asset.pageTextures }

    public func withDrawBatches(_ body: ([SpineDrawBatch]) throws -> Void) rethrows {
        try body(SpineBatchList(first: spine_skeleton_drawable_render(handle)).drawBatches)
    }
}
