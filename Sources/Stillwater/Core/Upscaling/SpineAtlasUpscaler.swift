import Accelerate
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lets a newer wallpaper load stop an upscale that is no longer needed.
final class UpscaleCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }
}

/// Source crop origin in model output, destination origin in the result, and the size to copy.
struct BlendRegion {
    let cropX: Int
    let cropY: Int
    let destX: Int
    let destY: Int
    let width: Int
    let height: Int
}

/// RGBA pixels with premultiplied alpha, row-major, 8 bits per channel.
struct PremultipliedImage {
    var width: Int
    var height: Int
    var bytes: [UInt8]

    static func load(from url: URL) throws -> PremultipliedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: PremultipliedImage.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)) != nil
        }
        guard drawn else { throw CocoaError(.fileReadUnknown) }
        return PremultipliedImage(width: width, height: height, bytes: bytes)
    }

    private static var colorSpace: CGColorSpace {
        CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    }

    /// Lanczos resampling in premultiplied space avoids dark halos around transparent edges.
    func lanczos(factor: Int) throws -> PremultipliedImage {
        var output = PremultipliedImage(width: width * factor, height: height * factor, bytes: [])
        output.bytes = [UInt8](repeating: 0, count: output.width * output.height * 4)
        try bytes.withUnsafeBytes { inBytes in
            try output.bytes.withUnsafeMutableBytes { outBytes in
                var src = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: inBytes.baseAddress), height: vImagePixelCount(height),
                    width: vImagePixelCount(width), rowBytes: width * 4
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

    func writePNG(to url: URL) throws {
        let partial = url.deletingLastPathComponent().appendingPathComponent(".partial-\(url.lastPathComponent)")
        // The page is encoded straight from its own bytes: the context only reads them, and the encoded file is
        // complete before the closure ends, so nothing keeps pointing at the buffer.
        let written = bytes.withUnsafeBytes { buffer -> Bool in
            guard let image = CGContext(
                      data: UnsafeMutableRawPointer(mutating: buffer.baseAddress), width: width, height: height,
                      bitsPerComponent: 8, bytesPerRow: width * 4, space: PremultipliedImage.colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )?.makeImage(),
                  let target = CGImageDestinationCreateWithURL(
                      partial as CFURL, UTType.png.identifier as CFString, 1, nil
                  )
            else { return false }
            CGImageDestinationAddImage(target, image, nil)
            return CGImageDestinationFinalize(target)
        }
        guard written else { throw CocoaError(.fileWriteUnknown) }
        // A page may be reloaded while a later one is written, so a page must never be seen half-written.
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: partial)
        } else {
            try FileManager.default.moveItem(at: partial, to: url)
        }
    }

    func hasVisiblePixels(originX: Int, originY: Int, width rectWidth: Int, height rectHeight: Int) -> Bool {
        let minX = max(0, originX), maxX = min(width, originX + rectWidth)
        let minY = max(0, originY), maxY = min(height, originY + rectHeight)
        guard minX < maxX, minY < maxY else { return false }
        for row in minY ..< maxY {
            for column in minX ..< maxX where bytes[(row * width + column) * 4 + 3] != 0 { return true }
        }
        return false
    }

    /// Straight (non-premultiplied) color with transparent pixels filled from visible neighbors.
    ///
    /// Models trained on opaque images produce gray fringes when fed premultiplied color over black.
    func bledStraightColor(passes: Int = 12) -> [UInt8] {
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
            // Pixels filled during a pass only count as neighbors in the next one.
            var newlyFilled: [Int] = []
            for row in 0 ..< height {
                for column in 0 ..< width where !filled[row * width + column] {
                    var sum = (0, 0, 0), count = 0
                    for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let nx = column + dx, ny = row + dy
                        guard nx >= 0, ny >= 0, nx < width, ny < height, filled[ny * width + nx] else { continue }
                        let src = (ny * width + nx) * 4
                        sum.0 += Int(color[src]); sum.1 += Int(color[src + 1]); sum.2 += Int(color[src + 2])
                        count += 1
                    }
                    guard count > 0 else { continue }
                    let dst = (row * width + column) * 4
                    color[dst] = UInt8(sum.0 / count); color[dst + 1] = UInt8(sum.1 / count)
                    color[dst + 2] = UInt8(sum.2 / count)
                    newlyFilled.append(row * width + column)
                }
            }
            for index in newlyFilled { filled[index] = true }
        }
        return color
    }

    /// Copies a `size` square window from `color` (see `bledStraightColor`), replicating edge pixels.
    func fillWindow(_ window: inout [UInt8], from color: [UInt8], size: Int, originX: Int, originY: Int) {
        for row in 0 ..< size {
            let sourceRow = min(max(originY + row, 0), height - 1)
            for column in 0 ..< size {
                let sourceColumn = min(max(originX + column, 0), width - 1)
                let src = (sourceRow * width + sourceColumn) * 4, dst = (row * size + column) * 4
                window[dst] = color[src]
                window[dst + 1] = color[src + 1]
                window[dst + 2] = color[src + 2]
                window[dst + 3] = 255
            }
        }
    }

    /// Replaces color from straight-color model output, premultiplying by this image's alpha.
    mutating func blendColor(from output: [UInt8], outputWidth: Int, region: BlendRegion) {
        for row in 0 ..< region.height {
            for column in 0 ..< region.width {
                let src = ((region.cropY + row) * outputWidth + region.cropX + column) * 4
                let dst = ((region.destY + row) * width + region.destX + column) * 4
                let alpha = Int(bytes[dst + 3])
                bytes[dst] = UInt8((Int(output[src]) * alpha + 127) / 255)
                bytes[dst + 1] = UInt8((Int(output[src + 1]) * alpha + 127) / 255)
                bytes[dst + 2] = UInt8((Int(output[src + 2]) * alpha + 127) / 255)
            }
        }
    }
}

/// Creates temporary upscaled copies of Spine atlas pages.
///
/// The rewritten atlas keeps the same normalized UVs because `size`, `bounds`, and `offsets`
/// are all multiplied by the same factor, so the skeleton renders at the same size with more texels per unit.
enum SpineAtlasUpscaler {
    /// Runs one upscale at a time because each page needs several hundred megabytes of working memory.
    private static let lock = NSLock()
    /// Folders being written right now; cleanup must not delete them.
    private static var activeDirectories = Set<URL>()
    private static let activeLock = NSLock()

    /// Upscaled pages live here only while a desktop window uses them; nothing is cached across launches.
    private static var temporaryRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Stillwater-Upscale", isDirectory: true)
    }

    /// Deletes upscaled pages that are no longer in use. Pass the atlas that is still displayed to keep it.
    static func removeTemporaryFiles(keeping atlasURLs: [URL] = []) {
        let keep = Set(atlasURLs.map { $0.deletingLastPathComponent().standardizedFileURL })
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: temporaryRoot, includingPropertiesForKeys: nil
        )) ?? []
        activeLock.lock()
        let active = activeDirectories
        activeLock.unlock()
        for entry in entries {
            let path = entry.standardizedFileURL
            if keep.contains(path) || active.contains(path) { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// Atlas to load for the current settings, plus a message when upscaling failed and the original is used.
    struct Resolution {
        let url: URL
        let failure: String?
        var wasCancelled = false
    }

    /// Upscales off the main actor when enabled; falls back to the original atlas on failure.
    static func resolvedAtlas(
        _ atlasURL: URL,
        cancellation: UpscaleCancellation = UpscaleCancellation(),
        progress: @escaping @Sendable (Double) -> Void = { _ in },
        pageFinished: (@Sendable (URL) -> Void)? = nil
    ) async -> Resolution {
        let mode = SpineRenderingSettings.upscaleMode
        guard mode != .off else { return Resolution(url: atlasURL, failure: nil) }
        return await Task.detached(priority: .userInitiated) {
            do {
                let url = try makeUpscaledAtlas(
                    for: atlasURL, mode: mode, cancellation: cancellation,
                    progress: progress, pageFinished: pageFinished
                )
                return Resolution(url: url, failure: nil)
            } catch is CancellationError {
                return Resolution(url: atlasURL, failure: nil, wasCancelled: true)
            } catch {
                NSLog("Atlas upscale failed, using original: %@", String(describing: error))
                return Resolution(url: atlasURL, failure: error.localizedDescription)
            }
        }.value
    }

    private static func makeUpscaledAtlas(
        for atlasURL: URL,
        mode: SpineUpscaleMode,
        cancellation: UpscaleCancellation,
        progress: (Double) -> Void,
        pageFinished: (@Sendable (URL) -> Void)?
    ) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let atlasText = try String(contentsOf: atlasURL, encoding: .utf8)
        // Premultiplied pages would need a different decode path; keep the original.
        guard !atlasText.contains("pma: true") else { throw CocoaError(.featureUnsupported) }
        let sourceDirectory = atlasURL.deletingLastPathComponent()
        let pageNames = pageNames(in: atlasText)
        guard !pageNames.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let directory = temporaryRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let outputAtlas = directory.appendingPathComponent(atlasURL.lastPathComponent)

        let tileUpscaler = try makeTileUpscaler(for: mode)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        activeLock.lock()
        activeDirectories.insert(directory.standardizedFileURL)
        activeLock.unlock()
        defer {
            activeLock.lock()
            activeDirectories.remove(directory.standardizedFileURL)
            activeLock.unlock()
        }
        do {
            // With early display, every page is enlarged first so the atlas is consistent after each page.
            let showsEarly = tileUpscaler != nil && pageNames.count > 1 && pageFinished != nil
                && SpineRenderingSettings.upscaleProgressive
            let rewritten = rewrite(atlasText, factor: mode.factor)
            if showsEarly {
                for name in pageNames {
                    try cancellation.check()
                    let page = try PremultipliedImage.load(from: sourceDirectory.appendingPathComponent(name))
                    try page.lanczos(factor: mode.factor).writePNG(to: directory.appendingPathComponent(name))
                }
                try rewritten.write(to: outputAtlas, atomically: true, encoding: .utf8)
            }
            let pageCount = Double(pageNames.count)
            for (index, name) in pageNames.enumerated() {
                try cancellation.check()
                let page = try PremultipliedImage.load(from: sourceDirectory.appendingPathComponent(name))
                var result = try page.lanczos(factor: mode.factor)
                try tileUpscaler?.refine(result: &result, from: page, cancellation: cancellation) { fraction in
                    progress((Double(index) + fraction) / pageCount)
                }
                try result.writePNG(to: directory.appendingPathComponent(name))
                progress(Double(index + 1) / pageCount)
                if showsEarly, index < pageNames.count - 1 { pageFinished?(outputAtlas) }
            }
            try rewritten.write(to: outputAtlas, atomically: true, encoding: .utf8)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return outputAtlas
    }

    private static func makeTileUpscaler(for mode: SpineUpscaleMode) throws -> CoreMLTileUpscaler? {
        guard case let .model(id) = mode else { return nil }
        guard let model = UpscaleModelCatalog.model(id: id),
              let compiled = UpscaleModelStore.compiledModelURL(for: id)
        else { throw CocoaError(.fileNoSuchFile) }
        return try CoreMLTileUpscaler(
            compiledModelURL: compiled,
            inputSize: model.inputSize,
            computeUnits: SpineRenderingSettings.upscaleComputeUnits.mlComputeUnits,
            batchSize: SpineRenderingSettings.upscaleBatchSize
        )
    }

    /// Page names are the unindented lines without a colon that start a block.
    private static func pageNames(in text: String) -> [String] {
        var names = [String]()
        var previousBlank = true
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                previousBlank = true
                continue
            }
            if previousBlank, !line.contains(":") { names.append(line.trimmingCharacters(in: .whitespaces)) }
            previousBlank = false
        }
        return names
    }

    private static func rewrite(_ text: String, factor: Int) -> String {
        // Both atlas layouts: legacy (xy/size/orig/offset) and current (bounds/offsets).
        let scaledKeys: Set = ["size", "bounds", "offsets", "xy", "orig", "offset", "split", "pad"]
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { rawLine -> String in
            let line = String(rawLine)
            guard let colon = line.firstIndex(of: ":") else { return line }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard scaledKeys.contains(key) else { return line }
            let values = line[line.index(after: colon)...].split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard values.allSatisfy({ Int($0) != nil }) else { return line }
            return String(line[...colon]) + " " + values.map { String(Int($0)! * factor) }.joined(separator: ", ")
        }.joined(separator: "\n")
    }
}
