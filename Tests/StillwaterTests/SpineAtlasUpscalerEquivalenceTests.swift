import Accelerate
import ImageIO
@testable import Stillwater
import UniformTypeIdentifiers
import XCTest

/// The upscaler avoids copying whole pages. These tests keep the straightforward versions of the same steps
/// (copy first, then work on the copy) and require byte-identical results, so a change in memory use can never
/// change a page. The last test runs the whole pipeline on a real export (`SPINE42_ATLAS`) in Lanczos mode.
final class SpineAtlasUpscalerEquivalenceTests: XCTestCase {
    // MARK: Reference versions

    private func referenceLanczos(_ image: PremultipliedImage, factor: Int) throws -> PremultipliedImage {
        var input = image.bytes
        var output = PremultipliedImage(width: image.width * factor, height: image.height * factor, bytes: [])
        output.bytes = [UInt8](repeating: 0, count: output.width * output.height * 4)
        try input.withUnsafeMutableBytes { inBytes in
            try output.bytes.withUnsafeMutableBytes { outBytes in
                var src = vImage_Buffer(
                    data: inBytes.baseAddress, height: vImagePixelCount(image.height),
                    width: vImagePixelCount(image.width), rowBytes: image.width * 4
                )
                var dst = vImage_Buffer(
                    data: outBytes.baseAddress, height: vImagePixelCount(output.height),
                    width: vImagePixelCount(output.width), rowBytes: output.width * 4
                )
                let error = vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(kvImageHighQualityResampling))
                guard error == kvImageNoError else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        return output
    }

    private func referenceWritePNG(_ image: PremultipliedImage, to url: URL) throws {
        var copy = image.bytes
        let cgImage: CGImage? = copy.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        }
        let target = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        try CGImageDestinationAddImage(target, XCTUnwrap(cgImage), nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
    }

    private func referenceBledStraightColor(_ image: PremultipliedImage, passes: Int) -> [UInt8] {
        let width = image.width, height = image.height, bytes = image.bytes
        var color = [UInt8](repeating: 0, count: width * height * 4)
        var filled = [Bool](repeating: false, count: width * height)
        for index in 0 ..< width * height {
            let alpha = Int(bytes[index * 4 + 3])
            guard alpha > 0 else { continue }
            filled[index] = true
            for channel in 0 ..< 3 {
                color[index * 4 + channel] = UInt8(min(255, Int(bytes[index * 4 + channel]) * 255 / alpha))
            }
        }
        for _ in 0 ..< passes {
            let previous = filled
            for row in 0 ..< height {
                for column in 0 ..< width where !previous[row * width + column] {
                    var sum = (0, 0, 0), count = 0
                    for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let nx = column + dx, ny = row + dy
                        guard nx >= 0, ny >= 0, nx < width, ny < height, previous[ny * width + nx] else { continue }
                        let src = (ny * width + nx) * 4
                        sum.0 += Int(color[src]); sum.1 += Int(color[src + 1]); sum.2 += Int(color[src + 2])
                        count += 1
                    }
                    guard count > 0 else { continue }
                    let dst = (row * width + column) * 4
                    color[dst] = UInt8(sum.0 / count); color[dst + 1] = UInt8(sum.1 / count)
                    color[dst + 2] = UInt8(sum.2 / count)
                    filled[row * width + column] = true
                }
            }
        }
        return color
    }

    // MARK: Synthetic page

    /// Soft shapes with partial alpha and fully transparent gaps, so every step has something to do.
    private func syntheticPage(width: Int = 97, height: Int = 61) -> PremultipliedImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0 ..< height {
            for column in 0 ..< width {
                let dx = Double(column - 30), dy = Double(row - 28), distance = (dx * dx + dy * dy).squareRoot()
                let second = ((Double(column - 70) * 0.8).magnitude + Double(row - 20).magnitude)
                let alpha = max(0, min(255, Int((24 - distance) * 14))) | max(0, min(255, Int((14 - second) * 20)))
                let index = (row * width + column) * 4
                bytes[index + 3] = UInt8(alpha)
                bytes[index] = UInt8(alpha * (column * 3 % 256) / 255)
                bytes[index + 1] = UInt8(alpha * (row * 5 % 256) / 255)
                bytes[index + 2] = UInt8(alpha * ((column + row) * 2 % 256) / 255)
            }
        }
        return PremultipliedImage(width: width, height: height, bytes: bytes)
    }

    private func temporaryURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
    }

    // MARK: Tests

    func testLanczosMatchesTheCopyingVersion() throws {
        let page = syntheticPage()
        for factor in [2, 4] {
            XCTAssertEqual(try page.lanczos(factor: factor).bytes, try referenceLanczos(page, factor: factor).bytes)
        }
    }

    func testPNGMatchesTheCopyingVersionByteForByte() throws {
        let image = try syntheticPage().lanczos(factor: 2)
        let current = temporaryURL("current.png"), reference = temporaryURL("reference.png")
        defer {
            try? FileManager.default.removeItem(at: current)
            try? FileManager.default.removeItem(at: reference)
        }
        try image.writePNG(to: current)
        try referenceWritePNG(image, to: reference)
        XCTAssertEqual(try Data(contentsOf: current), try Data(contentsOf: reference))
    }

    func testBleedMatchesTheCopyingVersion() {
        let page = syntheticPage()
        for passes in [1, 3, 12] {
            XCTAssertEqual(page.bledStraightColor(passes: passes), referenceBledStraightColor(page, passes: passes))
        }
    }

    /// Whole pipeline on real pages: every PNG of a Lanczos 2x upscale equals the reference steps applied to the
    /// original page.
    func testRealPagesUpscaleToTheSameBytes() async throws {
        guard let atlas = ProcessInfo.processInfo.environment["SPINE42_ATLAS"] else {
            throw XCTSkip("Set SPINE42_ATLAS.")
        }
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: SpineRenderingSettings.upscaleModeKey)
        defer { defaults.set(saved, forKey: SpineRenderingSettings.upscaleModeKey) }
        defaults.set("lanczos2", forKey: SpineRenderingSettings.upscaleModeKey)

        let atlasURL = URL(fileURLWithPath: atlas)
        let resolution = await SpineAtlasUpscaler.resolvedAtlas(atlasURL)
        XCTAssertNil(resolution.failure)
        XCTAssertNotEqual(resolution.url, atlasURL, "the atlas was upscaled")
        let outputDirectory = resolution.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: outputDirectory) }
        let names = try FileManager.default.contentsOfDirectory(atPath: outputDirectory.path)
        let pages = names.filter { $0.hasSuffix(".png") }
        XCTAssertFalse(pages.isEmpty)
        for name in pages.sorted() {
            let sourceURL = atlasURL.deletingLastPathComponent().appendingPathComponent(name)
            let source = try PremultipliedImage.load(from: sourceURL)
            let expected = temporaryURL(name)
            defer { try? FileManager.default.removeItem(at: expected) }
            try referenceWritePNG(referenceLanczos(source, factor: 2), to: expected)
            let produced = try Data(contentsOf: outputDirectory.appendingPathComponent(name))
            XCTAssertTrue(try produced == Data(contentsOf: expected), "\(name) differs")
        }
    }
}
