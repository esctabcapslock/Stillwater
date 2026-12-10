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

    init(compiledModelURL: URL, inputSize: Int) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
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
    func refine(result: inout PremultipliedImage, from source: PremultipliedImage) throws {
        let size = inputSize, margin = Self.margin, core = size - 2 * margin, scale = Self.scale
        precondition(result.width == source.width * scale && result.height == source.height * scale)
        var window = [UInt8](repeating: 0, count: size * size * 4)
        let color = source.bledStraightColor()
        for tileY in stride(from: 0, to: source.height, by: core) {
            for tileX in stride(from: 0, to: source.width, by: core) {
                let coreWidth = min(core, source.width - tileX), coreHeight = min(core, source.height - tileY)
                guard source.hasVisiblePixels(
                    x: tileX - margin, y: tileY - margin, width: coreWidth + 2 * margin, height: coreHeight + 2 * margin
                ) else { continue }
                source.fillWindow(&window, from: color, size: size, originX: tileX - margin, originY: tileY - margin)
                let output = try predict(window: window)
                result.blendColor(
                    from: output, outputWidth: size * scale,
                    cropX: margin * scale, cropY: margin * scale,
                    destX: tileX * scale, destY: tileY * scale,
                    width: coreWidth * scale, height: coreHeight * scale
                )
            }
        }
    }

    /// Returns RGBA bytes for a `size * scale` square output.
    private func predict(window: [UInt8]) throws -> [UInt8] {
        let size = inputSize, outSize = inputSize * Self.scale
        let provider: MLFeatureProvider
        if usesImageIO {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(
                kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer
            )
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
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
            CVPixelBufferUnlockBaseAddress(buffer, [])
            provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: buffer)])
        } else {
            let array = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
            let pointer = array.dataPointer.assumingMemoryBound(to: Float.self)
            let channelStride = array.strides[1].intValue, rowStride = array.strides[2].intValue
            let columnStride = array.strides[3].intValue
            for row in 0 ..< size {
                for column in 0 ..< size {
                    let src = (row * size + column) * 4
                    for channel in 0 ..< 3 {
                        pointer[channel * channelStride + row * rowStride + column * columnStride] =
                            Float(window[src + channel]) / 255
                    }
                }
            }
            provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: array)])
        }

        let prediction = try model.prediction(from: provider)
        var output = [UInt8](repeating: 255, count: outSize * outSize * 4)
        if usesImageIO {
            guard let buffer = prediction.featureValue(for: outputName)?.imageBufferValue else {
                throw CocoaError(.fileReadUnknown)
            }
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
        } else {
            guard let array = prediction.featureValue(for: outputName)?.multiArrayValue else {
                throw CocoaError(.fileReadUnknown)
            }
            let channelStride = array.strides[1].intValue, rowStride = array.strides[2].intValue
            let columnStride = array.strides[3].intValue
            guard array.dataType == .float32 else { throw CocoaError(.featureUnsupported) }
            let values = array.dataPointer.assumingMemoryBound(to: Float.self)
            for row in 0 ..< outSize {
                for column in 0 ..< outSize {
                    let dst = (row * outSize + column) * 4
                    for channel in 0 ..< 3 {
                        let value = values[channel * channelStride + row * rowStride + column * columnStride]
                        output[dst + channel] = UInt8(max(0, min(255, (value * 255).rounded())))
                    }
                }
            }
        }
        return output
    }
}
