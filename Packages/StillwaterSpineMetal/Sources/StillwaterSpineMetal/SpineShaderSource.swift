import simd

/// Per-draw values shared by the vertex and fragment stages. Layout must match `DrawUniforms` in the shader.
struct DrawUniforms {
    /// Skeleton coordinates to clip space.
    var transform: simd_float4x4
    /// Nonzero when the target encodes to sRGB, so tints are converted to linear like the texture samples.
    var linearTint: UInt32
}

/// Per-page value for the fragment stage. Layout must match `PageUniforms` in the shader.
struct PageUniforms {
    /// Nonzero when the page holds straight alpha and samples must be premultiplied after sRGB decoding.
    var straightAlpha: UInt32
}

/// Compiled at run time, which keeps the package free of a separate Metal library resource.
enum SpineShaderSource {
    static let vertexFunction = "spine_vertex"
    static let fragmentFunction = "spine_fragment"

    static let code = """
    #include <metal_stdlib>
    using namespace metal;

    struct DrawUniforms {
        float4x4 transform;
        uint linearTint;
    };

    struct PageUniforms {
        uint straightAlpha;
    };

    struct VertexIn {
        float2 position [[attribute(0)]];
        float2 uv [[attribute(1)]];
        float4 color [[attribute(2)]];
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
        float4 tint;
    };

    static float3 decodeSRGB(float3 value) {
        float3 low = value / 12.92;
        float3 high = pow((value + 0.055) / 1.055, 2.4);
        return select(high, low, value <= 0.04045);
    }

    vertex VertexOut spine_vertex(VertexIn in [[stage_in]], constant DrawUniforms &uniforms [[buffer(3)]]) {
        VertexOut out;
        out.position = uniforms.transform * float4(in.position, 0.0, 1.0);
        out.uv = in.uv;
        float3 rgb = uniforms.linearTint != 0 ? decodeSRGB(in.color.rgb) : in.color.rgb;
        // Tints arrive with straight alpha and are premultiplied here; samples are premultiplied below.
        out.tint = float4(rgb * in.color.a, in.color.a);
        return out;
    }

    fragment float4 spine_fragment(
        VertexOut in [[stage_in]],
        texture2d<float> page [[texture(0)]],
        sampler pageSampler [[sampler(0)]],
        constant PageUniforms &pageUniforms [[buffer(0)]]
    ) {
        float4 texel = page.sample(pageSampler, in.uv);
        // A straight-alpha sRGB page was decoded to linear by sampling; premultiply only now, in linear light.
        if (pageUniforms.straightAlpha != 0) {
            texel.rgb *= texel.a;
        }
        return texel * in.tint;
    }
    """
}
