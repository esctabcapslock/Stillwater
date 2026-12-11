import AppKit

extension DesktopWallpaperManager {
    func resolveDisplayAtlases(
        _ atlasURLs: [URL],
        pageApplied: @escaping @Sendable (Int, URL) -> Void
    ) async -> ([SpineAtlasUpscaler.Resolution], SpineUpscaleMode) {
        upscaleCancellation?.cancel()
        intermediateAtlases = [:]
        let cancellation = UpscaleCancellation()
        upscaleCancellation = cancellation
        let mode = beginUpscaleStatus()
        let report = makeUpscaleProgressReporter(mode: mode, cancellation: cancellation)
        var resolutions: [SpineAtlasUpscaler.Resolution] = []
        for (index, atlasURL) in atlasURLs.enumerated() {
            let count = Double(atlasURLs.count)
            let resolution = await SpineAtlasUpscaler.resolvedAtlas(
                atlasURL,
                cancellation: cancellation,
                progress: { report((Double(index) + $0) / count) },
                pageFinished: { pageApplied(index, $0) }
            )
            intermediateAtlases[index] = resolution.url
            resolutions.append(resolution)
            if resolution.wasCancelled { break }
        }
        return (resolutions, mode)
    }

    func beginUpscaleStatus() -> SpineUpscaleMode {
        let mode = SpineRenderingSettings.upscaleMode
        if mode != .off { onUpscaleStatus?(.processing(name: mode.displayName, fraction: 0, startedAt: Date())) }
        return mode
    }

    /// Returns a thread-safe callback that forwards progress to the main actor, at most once per percent.
    func makeUpscaleProgressReporter(
        mode: SpineUpscaleMode,
        cancellation: UpscaleCancellation
    ) -> @Sendable (Double) -> Void {
        let name = mode.displayName
        let start = Date()
        let lastPercent = LockedValue(-1)
        return { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard !cancellation.isCancelled, lastPercent.exchange(percent) != percent else { return }
            Task { @MainActor in
                guard !cancellation.isCancelled else { return }
                self?.onUpscaleStatus?(.processing(name: name, fraction: fraction, startedAt: start))
            }
        }
    }

    /// Reloads the desktop with a page-by-page upscale in progress. Skipped while another reload runs, and
    /// dropped when the final windows have already been installed.
    func showIntermediateUpscale(_ request: SpineWindowRequest, index: Int, url: URL) async {
        intermediateAtlases[index] = url
        guard pendingSpineLoadID == request.requestID, !isApplyingIntermediate,
              let characterAtlas = intermediateAtlases[0]
        else { return }
        isApplyingIntermediate = true
        defer { isApplyingIntermediate = false }
        guard let created = try? await makeSpineWindows(
            request, atlasURL: characterAtlas, backgroundAtlasURL: intermediateAtlases[1]
        ), pendingSpineLoadID == request.requestID else { return }
        installSpineWindows(created)
    }
}
