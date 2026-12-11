import CoreGraphics
import Foundation
import ImageIO

/// Pixels of one atlas page as tightly packed RGBA8.
struct PagePixels {
    var width: Int
    var height: Int
    var bytes: [UInt8]

    var bytesPerRow: Int { width * 4 }
}

/// How a decoded page stores its color relative to alpha.
enum PageAlpha {
    /// Color multiplied by alpha, in the file's sRGB encoding. Correct for blending gamma-encoded values.
    case premultiplied
    /// Color independent of alpha, in the file's sRGB encoding. Needed when the GPU decodes sRGB before
    /// blending: premultiplying encoded values and decoding them afterwards darkens every partly transparent pixel.
    case straight
}

/// Decodes atlas page images into RGBA8 with the requested alpha form.
///
/// Pages exported with premultiplied alpha store premultiplied values in a file that image decoders treat as
/// straight alpha, so their stored bytes are read without any alpha conversion and only divided by alpha when
/// straight values are requested. Straight-alpha pages are read as stored, or drawn into a premultiplied bitmap.
enum PageImageDecoder {
    static func decode(url: URL, storedPremultiplied: Bool, alpha: PageAlpha) throws -> PagePixels {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else {
            throw SpineGraphicsError.pageImageUnreadable(url)
        }
        switch alpha {
        case .premultiplied:
            if storedPremultiplied, let pixels = storedBytes(of: image) {
                return pixels
            }
            guard let pixels = drawPremultiplied(image) else {
                throw SpineGraphicsError.pageImageUnreadable(url)
            }
            return pixels
        case .straight:
            // Stored samples are straight unless the atlas or the decoder says they are premultiplied.
            if var pixels = storedBytes(of: image) {
                let decodedPremultiplied = [.premultipliedLast, .premultipliedFirst].contains(image.alphaInfo)
                if storedPremultiplied || decodedPremultiplied { unpremultiply(&pixels) }
                return pixels
            }
            guard var pixels = drawPremultiplied(image) else {
                throw SpineGraphicsError.pageImageUnreadable(url)
            }
            unpremultiply(&pixels)
            return pixels
        }
    }

    /// Divides color by alpha. Fully transparent pixels become transparent black.
    private static func unpremultiply(_ pixels: inout PagePixels) {
        pixels.bytes.withUnsafeMutableBufferPointer { bytes in
            for pixel in stride(from: 0, to: bytes.count, by: 4) {
                let alpha = Int(bytes[pixel + 3])
                guard alpha < 255 else { continue }
                for channel in pixel ..< pixel + 3 {
                    bytes[channel] = alpha == 0 ? 0 : UInt8(min(255, (Int(bytes[channel]) * 255 + alpha / 2) / alpha))
                }
            }
        }
    }

    /// Copies the stored 8-bit samples into RGBA order without touching alpha, or nil for layouts it does not read.
    private static func storedBytes(of image: CGImage) -> PagePixels? {
        guard image.bitsPerComponent == 8,
              image.bitsPerPixel == 32 || image.bitsPerPixel == 24,
              let layout = ChannelLayout(image: image),
              let data = image.dataProvider?.data,
              let base = CFDataGetBytePtr(data)
        else { return nil }
        let width = image.width
        let height = image.height
        let stride = image.bitsPerPixel / 8
        let rowBytes = image.bytesPerRow
        guard CFDataGetLength(data) >= rowBytes * (height - 1) + width * stride else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBufferPointer { out in
            for row in 0 ..< height {
                let input = base + row * rowBytes
                for column in 0 ..< width {
                    let pixel = input + column * stride
                    let target = (row * width + column) * 4
                    out[target] = pixel[layout.red]
                    out[target + 1] = pixel[layout.green]
                    out[target + 2] = pixel[layout.blue]
                    out[target + 3] = layout.alpha.map { pixel[$0] } ?? 255
                }
            }
        }
        return PagePixels(width: width, height: height, bytes: bytes)
    }

    private static func drawPremultiplied(_ image: CGImage) -> PagePixels? {
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? PagePixels(width: width, height: height, bytes: bytes) : nil
    }
}

/// Byte offsets of each channel inside one stored pixel.
private struct ChannelLayout {
    var red: Int
    var green: Int
    var blue: Int
    var alpha: Int?

    init?(image: CGImage) {
        let stride = image.bitsPerPixel / 8
        guard var order = Self.namedOrder(image.alphaInfo), (stride == 3) == (image.alphaInfo == .none) else {
            return nil
        }
        let byteOrder = image.bitmapInfo.intersection(.byteOrderMask)
        if byteOrder == .byteOrder32Little, stride == 4 {
            order = order.map { $0.map { 3 - $0 } }
        } else if byteOrder != [], byteOrder != .byteOrder32Big, byteOrder != .byteOrderDefault {
            return nil
        }
        guard let red = order[0], let green = order[1], let blue = order[2] else { return nil }
        self.red = red
        self.green = green
        self.blue = blue
        alpha = order[3]
    }

    /// Offsets of red, green, blue and alpha as named by the alpha info, in big-endian (in-memory) order.
    private static func namedOrder(_ info: CGImageAlphaInfo) -> [Int?]? {
        switch info {
        case .last, .premultipliedLast: [0, 1, 2, 3]
        case .noneSkipLast: [0, 1, 2, nil]
        case .first, .premultipliedFirst: [1, 2, 3, 0]
        case .noneSkipFirst: [1, 2, 3, nil]
        case .none: [0, 1, 2, nil]
        default: nil
        }
    }
}
