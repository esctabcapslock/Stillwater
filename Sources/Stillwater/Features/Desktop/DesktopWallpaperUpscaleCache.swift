import AppKit

/// Remembers the upscaled pages of the last loaded skeleton so a new animation of the same source reuses them.
extension DesktopWallpaperManager {
    func upscaleCacheKey(for atlasURLs: [URL], mode: SpineUpscaleMode) -> String {
        atlasURLs.map(\.standardizedFileURL.path).joined(separator: "|") + "#" + mode.rawValue
    }

    /// Upscaled pages from an earlier load of the same atlases and mode, while the files still exist.
    func cachedUpscale(for atlasURLs: [URL]) -> [SpineAtlasUpscaler.Resolution]? {
        let mode = SpineRenderingSettings.upscaleMode
        guard mode != .off, let cache = upscaleCache,
              cache.key == upscaleCacheKey(for: atlasURLs, mode: mode),
              cache.resolutions.allSatisfy({ FileManager.default.fileExists(atPath: $0.url.path) })
        else { return nil }
        return cache.resolutions
    }

    func rememberUpscale(
        _ resolutions: [SpineAtlasUpscaler.Resolution],
        for atlasURLs: [URL],
        mode: SpineUpscaleMode
    ) {
        guard mode != .off, resolutions.allSatisfy({ $0.failure == nil && !$0.wasCancelled }) else {
            upscaleCache = nil
            return
        }
        upscaleCache = (upscaleCacheKey(for: atlasURLs, mode: mode), resolutions)
    }
}

/// Set by the controller's `onAfterPaint`, so a window swap can wait for the new view's first rendered frame.
final class FirstFrameSignal {
    /// Written and read on the main thread, where Metal views draw.
    private(set) var isDrawn = false

    func markDrawn() { isDrawn = true }
}

extension DesktopWallpaperManager {
    /// Closes the outgoing windows once every new window has painted. The wait is bounded so a view that never
    /// draws (for example a fully occluded one) cannot keep the old windows alive.
    static func closeWhenDrawn(previous: [NSWindow], replacement: [NSWindow], attempt: Int = 0) {
        let drawn = replacement.allSatisfy {
            ($0.contentView as? SpineInteractionHostView)?.firstFrame?.isDrawn ?? true
        }
        if drawn || attempt >= 100 {
            previous.forEach { $0.close() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            closeWhenDrawn(previous: previous, replacement: replacement, attempt: attempt + 1)
        }
    }
}
