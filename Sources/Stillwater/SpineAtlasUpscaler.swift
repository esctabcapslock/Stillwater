import Accelerate
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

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
        var input = bytes
        var output = PremultipliedImage(width: width * factor, height: height * factor, bytes: [])
        output.bytes = [UInt8](repeating: 0, count: output.width * output.height * 4)
        try input.withUnsafeMutableBytes { inBytes in
            try output.bytes.withUnsafeMutableBytes { outBytes in
                var src = vImage_Buffer(
                    data: inBytes.baseAddress, height: vImagePixelCount(height),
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
        var copy = bytes
        let image: CGImage? = copy.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: PremultipliedImage.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage()
        }
        guard let image,
              let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, image, nil)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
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

/// Creates cached upscaled copies of Spine atlas pages.
///
/// The rewritten atlas keeps the same normalized UVs because `size`, `bounds`, and `offsets`
/// are all multiplied by the same factor, so the skeleton renders at the same size with more texels per unit.
enum SpineAtlasUpscaler {
    /// Serializes cache writes so concurrent loads of the same atlas do the work once.
    private static let lock = NSLock()
    /// Upper bound for the on-disk cache; older entries are removed first.
    private static let maximumCacheBytes = 1_000_000_000

    /// Returns the atlas to load for the current settings, upscaling off the main actor when enabled.
    static func resolvedAtlasURL(_ atlasURL: URL) async -> URL {
        let mode = SpineRenderingSettings.upscaleMode
        guard mode != .off else { return atlasURL }
        return await Task.detached(priority: .userInitiated) {
            upscaledAtlasURL(for: atlasURL, mode: mode)
        }.value
    }

    /// Returns the upscaled atlas URL, or `atlasURL` itself when upscaling fails.
    static func upscaledAtlasURL(for atlasURL: URL, mode: SpineUpscaleMode) -> URL {
        do {
            return try makeUpscaledAtlas(for: atlasURL, mode: mode)
        } catch {
            NSLog("Atlas upscale failed, using original: %@", String(describing: error))
            return atlasURL
        }
    }

    static func cacheSizeDescription() -> String {
        var total = 0
        let files = FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: [.fileSizeKey])
        for case let url as URL in files ?? NSEnumerator() {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheRoot)
    }

    private static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stillwater/AtlasUpscale", isDirectory: true)
    }

    private static func makeUpscaledAtlas(for atlasURL: URL, mode: SpineUpscaleMode) throws -> URL {
        lock.lock()
        defer { lock.unlock() }
        let atlasText = try String(contentsOf: atlasURL, encoding: .utf8)
        // Premultiplied pages would need a different decode path; keep the original.
        guard !atlasText.contains("pma: true") else { throw CocoaError(.featureUnsupported) }
        let sourceDirectory = atlasURL.deletingLastPathComponent()
        let pageNames = pageNames(in: atlasText)
        guard !pageNames.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let pageURLs = pageNames.map { sourceDirectory.appendingPathComponent($0) }
        let directory = cacheRoot.appendingPathComponent(
            cacheKey(mode: mode, atlasURL: atlasURL, pageURLs: pageURLs), isDirectory: true
        )
        let outputAtlas = directory.appendingPathComponent(atlasURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: outputAtlas.path) {
            // Mark as recently used so eviction removes the least recently used entries first.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: directory.path)
            return outputAtlas
        }

        var tileUpscaler: CoreMLTileUpscaler?
        if case let .model(id) = mode {
            guard let model = UpscaleModelCatalog.model(id: id),
                  let compiled = UpscaleModelStore.compiledModelURL(for: id)
            else { throw CocoaError(.fileNoSuchFile) }
            tileUpscaler = try CoreMLTileUpscaler(compiledModelURL: compiled, inputSize: model.inputSize)
        }

        let partial = directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".partial", isDirectory: true)
        try? FileManager.default.removeItem(at: partial)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        for name in pageNames {
            let page = try PremultipliedImage.load(from: sourceDirectory.appendingPathComponent(name))
            var result = try page.lanczos(factor: mode.factor)
            try tileUpscaler?.refine(result: &result, from: page)
            try result.writePNG(to: partial.appendingPathComponent(name))
        }
        try rewrite(atlasText, factor: mode.factor).write(
            to: partial.appendingPathComponent(atlasURL.lastPathComponent), atomically: true, encoding: .utf8
        )
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.moveItem(at: partial, to: directory)
        evictOldEntries(keeping: directory)
        return outputAtlas
    }

    /// Removes least recently used cache entries until the cache fits within `maximumCacheBytes`.
    private static func evictOldEntries(keeping current: URL) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: cacheRoot, includingPropertiesForKeys: keys
        ) else { return }
        let sized = entries.map { entry -> CacheEntry in
            let date = (try? entry.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return CacheEntry(url: entry, date: date, bytes: directorySize(entry))
        }.sorted { $0.date > $1.date }
        var total = 0
        for item in sized {
            total += item.bytes
            if total > maximumCacheBytes, item.url != current {
                try? FileManager.default.removeItem(at: item.url)
            }
        }
    }

    private struct CacheEntry {
        let url: URL
        let date: Date
        let bytes: Int
    }

    private static func directorySize(_ url: URL) -> Int {
        var total = 0
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])
        for case let file as URL in files ?? NSEnumerator() {
            total += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    private static func cacheKey(mode: SpineUpscaleMode, atlasURL: URL, pageURLs: [URL]) -> String {
        var parts = ["v3", mode.rawValue, atlasURL.path]
        for url in [atlasURL] + pageURLs {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            parts.append("\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)/\(values?.fileSize ?? 0)")
        }
        let digest = SHA256.hash(data: Data(parts.joined(separator: "|").utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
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
