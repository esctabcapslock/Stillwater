import Metal

/// Where one batch was copied inside a frame buffer, and how to draw it.
struct SpineBatchRange {
    var page: Int
    var blend: SpineBlend
    var positionOffset: Int
    var uvOffset: Int
    var colorOffset: Int
    var indexOffset: Int
    var indexCount: Int
}

/// Copies batches into one buffer: positions, UVs, colors and indices of each batch as separate blocks,
/// every block starting on a 16-byte boundary.
enum SpineBatchPacking {
    static func byteLength(of batches: [SpineDrawBatch]) -> Int {
        batches.reduce(0) { total, batch in
            total + align(batch.vertexCount * 8) * 2 + align(batch.vertexCount * 4) + align(batch.indexCount * 2)
        }
    }

    static func copy(_ batches: [SpineDrawBatch], into buffer: MTLBuffer) -> [SpineBatchRange] {
        let base = buffer.contents()
        var offset = 0
        func append(_ source: UnsafeRawPointer?, bytes: Int) -> Int {
            let start = offset
            if let source, bytes > 0 { (base + start).copyMemory(from: source, byteCount: bytes) }
            offset += align(bytes)
            return start
        }
        return batches.compactMap { batch in
            guard batch.vertexCount > 0, batch.indexCount > 0 else { return nil }
            let positions = append(batch.positions, bytes: batch.vertexCount * 8)
            let uvs = append(batch.uvs, bytes: batch.vertexCount * 8)
            let colors = append(batch.colors, bytes: batch.vertexCount * 4)
            let indices = append(batch.indices, bytes: batch.indexCount * 2)
            return SpineBatchRange(
                page: batch.page,
                blend: batch.blend,
                positionOffset: positions,
                uvOffset: uvs,
                colorOffset: colors,
                indexOffset: indices,
                indexCount: batch.indexCount
            )
        }
    }

    private static func align(_ bytes: Int) -> Int {
        (bytes + 15) & ~15
    }
}
