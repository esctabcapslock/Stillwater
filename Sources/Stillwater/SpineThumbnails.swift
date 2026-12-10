import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Small HEIC thumbnails of the first rendered frame, captured at the widest camera, so library tiles do not need a live Spine view.
enum SpineThumbnailStore {
    static let width = 2400
    /// Thumbnails are rendered zoomed out to this placement scale so later shrinking still finds art.
    static let captureScale: CGFloat = 0.25
    private static let version = "v5"

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stillwater/Thumbnails", isDirectory: true)
    }

    static func url(for id: UUID, animation: String) -> URL {
        let safe = animation.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "default"
        return directory.appendingPathComponent("\(id.uuidString)-\(version)-\(safe).heic")
    }

    /// Deletes every stored thumbnail of one wallpaper (one file per animation).
    static func remove(id: UUID) {
        let prefix = id.uuidString + "-"
        for file in storedFiles() where file.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Deletes thumbnails whose wallpaper is no longer in the library.
    static func removeOrphans(keeping ids: Set<UUID>) {
        let kept = ids.map { $0.uuidString + "-\(version)-" }
        for file in storedFiles() where !kept.contains(where: { file.lastPathComponent.hasPrefix($0) }) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func storedFiles() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    }

    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    static func sizeDescription() -> String {
        var total = 0
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        for case let url as URL in files ?? NSEnumerator() {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }

    /// Downscales `frame` to `width` pixels over a dark background and writes it as HEIC.
    /// Returns false when the frame is still fully transparent (nothing rendered yet).
    static func write(frame: CGImage, to url: URL) -> Bool {
        let height = max(1, Int((Double(frame.height) * Double(width) / Double(frame.width)).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(red: 0.16, green: 0.16, blue: 0.17, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let flattened = context.makeImage(), hasVisibleContent(frame) else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(target, flattened, [kCGImageDestinationLossyCompressionQuality: 0.45] as CFDictionary)
        return CGImageDestinationFinalize(target)
    }

    private static func hasVisibleContent(_ frame: CGImage) -> Bool {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(frame, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 8 }
    }
}

/// Generates thumbnails one at a time so only a single offscreen Spine view exists at any moment.
@MainActor
final class SpineThumbnailService {
    private var isBusy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Returns the stored thumbnail, or renders and stores one. `makePreview` must return a fresh Spine host view.
    func image(
        for wallpaper: Wallpaper,
        currentAnimation: @escaping () -> String,
        makePreview: () async -> NSView?,
        discardPreview: () -> Void
    ) async -> NSImage? {
        let storedURL = SpineThumbnailStore.url(for: wallpaper.id, animation: wallpaper.spineAnimation)
        if !wallpaper.spineAnimation.isEmpty, let stored = NSImage(contentsOf: storedURL) {
            return stored
        }
        await acquire()
        defer { release() }
        guard let view = await makePreview() else { return nil }
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1280, height: 720)
        let size = CGSize(width: 1200, height: 1200 * screen.height / max(1, screen.width))
        let window = view.window == nil ? SpinePreviewCapture.hostOffscreen(view, size: size) : nil
        if window != nil {
            (view as? SpinePlacementUpdating)?.updatePlacement(SpinePlacement(scale: SpineThumbnailStore.captureScale))
        }
        defer {
            if let window {
                window.contentView = nil
                window.close()
                discardPreview()
            }
        }
        // The first frames can be blank while the skeleton loads, so retry for a few seconds.
        for _ in 0 ..< 20 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let frame = SpinePreviewCapture.frameImage(from: view) else { continue }
            let url = SpineThumbnailStore.url(for: wallpaper.id, animation: currentAnimation())
            if SpineThumbnailStore.write(frame: frame, to: url) { return NSImage(contentsOf: url) }
        }
        return nil
    }

    private func acquire() async {
        if isBusy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            isBusy = true
        }
    }

    private func release() {
        if waiters.isEmpty {
            isBusy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Shows a stored thumbnail with the same placement behavior as the live Spine host view.
@MainActor
final class StaticSpineImageView: NSView, SpinePlacementUpdating {
    private let imageLayer = CALayer()
    private var placement = SpinePlacement()

    init(image: NSImage) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        imageLayer.contents = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        imageLayer.contentsGravity = .resizeAspectFill
        layer?.addSublayer(imageLayer)
    }

    required init?(coder _: NSCoder) { nil }

    func updatePlacement(_ placement: SpinePlacement) {
        self.placement = placement
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.bounds = bounds
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        imageLayer.position = CGPoint(x: bounds.midX + placement.offsetX, y: bounds.midY - placement.offsetY)
        let scale = placement.scale / SpineThumbnailStore.captureScale
        imageLayer.transform = CATransform3DMakeScale(scale, scale, 1)
        CATransaction.commit()
    }
}
