import CoreML
import CoreVideo
import Foundation

/// Runs a fixed-size 4x Core ML model over an image in overlapping tiles.
///
/// Models see straight color with transparent areas filled from neighbors. The caller supplies a Lanczos-scaled
/// image whose alpha is kept; this type only replaces color inside tiles that contain visible pixels.
final class CoreMLTileUpscaler {
    static let scale = 4
    private static let margin = 16

    private let model: MLModel
    private let inputName: String
    private let outputName: String
    private let inputSize: Int
    private let usesImageIO: Bool

    init(compiledModelURL: URL, inputSize: Int, computeUnits: MLComputeUnits) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledModelURL, configuration: configuration)
        guard let input = model.modelDescription.inputDescriptionsByName.first,
              let output = model.modelDescription.outputDescriptionsByName.first
        else { throw CocoaError(.fileReadCorruptFile) }
        inputName = input.key
        outputName = output.key
        usesImageIO = input.value.type == .image
        self.inputSize = inputSize
    }

    /// Replaces color in `result` (already `scale` times larger than `source`) with model output.
    func refine(
        result: inout PremultipliedImage,
        from source: PremultipliedImage,
        cancellation: UpscaleCancellation,
        progress: (Double) -> Void = { _ in }
    ) throws {
        let size = inputSize, margin = Self.margin, core = size - 2 * margin, scale = Self.scale
        precondition(result.width == source.width * scale && result.height == source.height * scale)
        var window = [UInt8](repeating: 0, count: size * size * 4)
        let color = source.bledStraightColor()
        let totalTiles = Double(((source.width + core - 1) / core) * ((source.height + core - 1) / core))
        var finishedTiles = 0.0
        for tileY in stride(from: 0, to: source.height, by: core) {
            for tileX in stride(from: 0, to: source.width, by: core) {
                try cancellation.check()
                defer {
                    finishedTiles += 1
                    progress(finishedTiles / totalTiles)
                }
                let coreWidth = min(core, source.width - tileX), coreHeight = min(core, source.height - tileY)
                guard source.hasVisiblePixels(
                    originX: tileX - margin, originY: tileY - margin,
                    width: coreWidth + 2 * margin, height: coreHeight + 2 * margin
                ) else { continue }
                source.fillWindow(&window, from: color, size: size, originX: tileX - margin, originY: tileY - margin)
                let output = try predict(window: window)
                result.blendColor(
                    from: output,
                    outputWidth: size * scale,
                    region: BlendRegion(
                        cropX: margin * scale, cropY: margin * scale,
                        destX: tileX * scale, destY: tileY * scale,
                        width: coreWidth * scale, height: coreHeight * scale
                    )
                )
            }
        }
    }

    /// Returns RGBA bytes for a `size * scale` square output.
    private func predict(window: [UInt8]) throws -> [UInt8] {
        let feature = usesImageIO ? try imageFeature(from: window) : try arrayFeature(from: window)
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: feature])
        let prediction = try model.prediction(from: provider)
        guard let value = prediction.featureValue(for: outputName) else { throw CocoaError(.fileReadUnknown) }
        return try usesImageIO ? imageOutput(from: value) : arrayOutput(from: value)
    }

    private var outputSize: Int { inputSize * Self.scale }

    private func imageFeature(from window: [UInt8]) throws -> MLFeatureValue {
        let size = inputSize
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
        )
        guard let buffer else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0 ..< size {
            for column in 0 ..< size {
                let src = (row * size + column) * 4, dst = row * stride + column * 4
                base[dst] = window[src + 2]
                base[dst + 1] = window[src + 1]
                base[dst + 2] = window[src]
                base[dst + 3] = 255
            }
        }
        return MLFeatureValue(pixelBuffer: buffer)
    }

    private func arrayFeature(from window: [UInt8]) throws -> MLFeatureValue {
        let size = inputSize
        let array = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
        let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
        let strides = array.strides.map(\.intValue)
        for row in 0 ..< size {
            for column in 0 ..< size {
                let src = (row * size + column) * 4
                for channel in 0 ..< 3 {
                    pointer[channel * strides[1] + row * strides[2] + column * strides[3]] =
                        Float(window[src + channel]) / 255
                }
            }
        }
        return MLFeatureValue(multiArray: array)
    }

    private func imageOutput(from value: MLFeatureValue) throws -> [UInt8] {
        guard let buffer = value.imageBufferValue else { throw CocoaError(.fileReadUnknown) }
        let outSize = outputSize
        var output = [UInt8](repeating: 255, count: outSize * outSize * 4)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for row in 0 ..< outSize {
            for column in 0 ..< outSize {
                let src = row * stride + column * 4, dst = (row * outSize + column) * 4
                output[dst] = base[src + 2]
                output[dst + 1] = base[src + 1]
                output[dst + 2] = base[src]
            }
        }
        return output
    }

    private func arrayOutput(from value: MLFeatureValue) throws -> [UInt8] {
        guard let array = value.multiArrayValue, array.dataType == .float32 else {
            throw CocoaError(.featureUnsupported)
        }
        let outSize = outputSize
        var output = [UInt8](repeating: 255, count: outSize * outSize * 4)
        let values = array.dataPointer.assumingMemoryBound(to: Float.self)
        let strides = array.strides.map(\.intValue)
        for row in 0 ..< outSize {
            for column in 0 ..< outSize {
                let dst = (row * outSize + column) * 4
                for channel in 0 ..< 3 {
                    let sample = values[channel * strides[1] + row * strides[2] + column * strides[3]]
                    output[dst + channel] = UInt8(max(0, min(255, (sample * 255).rounded())))
                }
            }
        }
        return output
    }
}
