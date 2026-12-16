import AVFoundation
import CoreGraphics

/// Picks a representative still for a video. The very first frame is often black (fade-ins, encoder lead-in),
/// so several points are sampled and the first reasonably bright one wins.
enum VideoFrameSelector {
    private static let fractions: [Double] = [0.1, 0.25, 0.5, 0.75, 0, 0.9]
    private static let brightEnough = 0.08

    static func representativeFrame(for url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = makeGenerator(for: asset)
        var taggedGenerator: AVAssetImageGenerator?
        let seconds = await (try? asset.load(.duration).seconds) ?? 0
        let duration = seconds.isFinite && seconds > 0 ? seconds : 0
        var best: (image: CGImage, brightness: Double)?
        for fraction in fractions {
            let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            guard var image = try? await generator.image(at: time).image else { continue }
            var level = brightness(of: image)
            if level < brightEnough {
                // Untagged video can decode to frames that draw as solid black; retry with explicit BT.709.
                if taggedGenerator == nil { taggedGenerator = await makeTaggedGenerator(for: asset) }
                if let retry = try? await taggedGenerator?.image(at: time).image {
                    let retryLevel = brightness(of: retry)
                    if retryLevel > level { (image, level) = (retry, retryLevel) }
                }
            }
            if level >= brightEnough { return image }
            if level > (best?.brightness ?? -1) { best = (image, level) }
        }
        return best?.image
    }

    /// The frame at `seconds`, used to show where playback currently is.
    static func frame(for url: URL, at seconds: Double) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        let image = try? await makeGenerator(for: asset).image(at: time).image
        if let image, brightness(of: image) >= brightEnough { return image }
        let retry = try? await makeTaggedGenerator(for: asset).image(at: time).image
        return [image, retry].compactMap { $0 }.max { brightness(of: $0) < brightness(of: $1) }
    }

    private static func makeGenerator(for asset: AVURLAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        return generator
    }

    /// A generator that renders through a composition with explicit BT.709 color properties.
    private static func makeTaggedGenerator(for asset: AVURLAsset) async -> AVAssetImageGenerator {
        let generator = makeGenerator(for: asset)
        if let composition = try? await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset) {
            composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            generator.videoComposition = composition
        }
        return generator
    }

    /// Mean luminance in 0...1 of a 16x16 downscale.
    static func brightness(of image: CGImage) -> Double {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drew = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drew else { return 0 }
        var total = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            total += 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1])
                + 0.0722 * Double(pixels[index + 2])
        }
        return total / Double(side * side) / 255
    }
}
