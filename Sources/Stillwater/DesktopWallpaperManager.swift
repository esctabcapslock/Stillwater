import AppKit
import Foundation

@MainActor
final class DesktopWallpaperManager {
    var windows: [NSScreen: NSWindow] = [:]
    private var activeURLs: [(url: URL, scoped: Bool)] = []
    var pendingSpineLoadID: UUID?
    var pausedBeforeBossKey = false
    /// Plays the sounds of the interaction file for every display.
    let audio = InteractionAudio()
    var onPlaybackError: ((Error) -> Void)?
    var onUpscaleStatus: ((SpineUpscaleStatus) -> Void)?
    var upscaleCancellation: UpscaleCancellation?
    var upscaleCache: (key: String, resolutions: [SpineAtlasUpscaler.Resolution])?
    var intermediateAtlases: [Int: URL] = [:]
    var isApplyingIntermediate = false
    private var spineInteractionEnabled = false
    private var globalInteractionMonitor: Any?
    var coverageTimer: Timer?
    private var frontmostAppObserver: NSObjectProtocol?
    private var frontmostBundleIdentifier: String?
    private var activeSpinePlacement = SpinePlacement()
    private(set) var isPlaybackPaused = false
    private var spineDebugMode = false
    private var isPointerPressed = false
    private var activeDragScreen: NSScreen?
    private var hoveredSpineScreen: NSScreen?
    private(set) var normalizedDesktopPointer: CGPoint?
    var onInteractionStateChange: ((Bool) -> Void)?
    var onDesktopPointerChange: ((CGPoint?) -> Void)?

    func setSpineInteractionEnabled(_ enabled: Bool) {
        guard spineInteractionEnabled != enabled else { return }
        spineInteractionEnabled = enabled
        if enabled {
            // The frontmost app only changes on app switches, so track it instead of asking on every mouse event.
            frontmostBundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            frontmostAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let identifier = app?.bundleIdentifier
                MainActor.assumeIsolated { self?.frontmostBundleIdentifier = identifier }
            }
            globalInteractionMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
            ) { [weak self] event in
                let eventType = event.type
                let screenPoint = NSEvent.mouseLocation
                Task { @MainActor in
                    self?.handleGlobalDesktopPointer(eventType: eventType, screenPoint: screenPoint)
                }
            }
        } else if let globalInteractionMonitor {
            NSEvent.removeMonitor(globalInteractionMonitor)
            self.globalInteractionMonitor = nil
            if let frontmostAppObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(frontmostAppObserver)
                self.frontmostAppObserver = nil
            }
            endSpineDrag()
        }
    }

    private func handleGlobalDesktopPointer(
        eventType: NSEvent.EventType,
        screenPoint: CGPoint
    ) {
        if eventType == .leftMouseUp {
            finishPetting(at: screenPoint)
            return
        }
        guard spineInteractionEnabled, frontmostBundleIdentifier == "com.apple.finder" else { return }
        if eventType == .leftMouseDown {
            beginPetting(at: screenPoint)
            return
        }
        if !isPointerPressed, eventType == .mouseMoved {
            trackHover(at: screenPoint)
            return
        }
        guard isPointerPressed else { return }
        guard let screen = screen(at: screenPoint) else {
            updateNormalizedPointer(screenPoint, relativeTo: activeDragScreen)
            sendPointer(nil, on: activeDragScreen)
            return
        }
        guard windows[screen] is DesktopSpineWindow else { return }
        if activeDragScreen != screen {
            sendPointer(nil, on: activeDragScreen)
            activeDragScreen = screen
        }
        updateNormalizedPointer(screenPoint, relativeTo: screen)
        sendPointer(screenPoint, on: screen, isPressed: true)
    }

    private func beginPetting(at point: CGPoint) {
        guard let screen = screen(at: point),
              windows[screen] is DesktopSpineWindow else { return }
        isPointerPressed = true
        activeDragScreen = screen
        onInteractionStateChange?(true)
        updateNormalizedPointer(point, relativeTo: screen)
        sendPointer(point, on: screen, isPressed: true)
    }

    private func trackHover(at point: CGPoint) {
        guard let screen = screen(at: point),
              windows[screen] is DesktopSpineWindow else { return }
        if hoveredSpineScreen != screen {
            sendPointer(nil, on: hoveredSpineScreen)
            hoveredSpineScreen = screen
        }
        updateNormalizedPointer(point, relativeTo: screen)
        sendPointer(point, on: screen, isPressed: false)
    }

    private func finishPetting(at point: CGPoint) {
        let screen = screen(at: point).flatMap { windows[$0] is DesktopSpineWindow ? $0 : nil }
            ?? activeDragScreen
            ?? hoveredSpineScreen
        if let screen {
            updateNormalizedPointer(point, relativeTo: screen)
            sendPointer(point, on: screen, isPressed: false)
            hoveredSpineScreen = screen
        }
        isPointerPressed = false
        activeDragScreen = nil
        onInteractionStateChange?(false)
    }

    private func screen(at point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }

    private func endSpineDrag() {
        guard isPointerPressed || activeDragScreen != nil || hoveredSpineScreen != nil else { return }
        sendPointer(nil, on: activeDragScreen)
        sendPointer(nil, on: hoveredSpineScreen)
        isPointerPressed = false
        activeDragScreen = nil
        hoveredSpineScreen = nil
        normalizedDesktopPointer = nil
        onDesktopPointerChange?(nil)
        onInteractionStateChange?(false)
    }

    private func updateNormalizedPointer(_ point: CGPoint, relativeTo screen: NSScreen?) {
        guard let screen else { return }
        let frame = screen.frame
        normalizedDesktopPointer = CGPoint(
            x: (point.x - frame.minX) / frame.width,
            y: (point.y - frame.minY) / frame.height
        )
        onDesktopPointerChange?(normalizedDesktopPointer)
    }

    private func sendPointer(_ point: CGPoint?, on screen: NSScreen?, isPressed: Bool = false) {
        guard let screen, let window = windows[screen] as? DesktopSpineWindow else { return }
        window.handleDesktopPointer(screenPoint: point, isPressed: isPressed)
    }

    func showVideo(at url: URL, audioEnabled: Bool, subtitlesEnabled: Bool, fit: VideoFit = .fill) {
        pendingSpineLoadID = nil
        isPlaybackPaused = false
        upscaleCancellation?.cancel()
        onUpscaleStatus?(.off)
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            onPlaybackError?(CocoaError(.fileReadNoPermission))
            return
        }
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        if !hasScopedAccess, !FileManager.default.isReadableFile(atPath: url.path) {
            onPlaybackError?(CocoaError(.fileReadNoPermission))
            return
        }
        stopActiveAccess()
        activeURLs = [(url, hasScopedAccess)]
        for screen in NSScreen.screens {
            let window = replaceWindow(for: screen, with: DesktopWallpaperWindow.self) {
                DesktopWallpaperWindow(screen: screen)
            }
            window.onPlaybackError = { [weak self] error in
                self?.onPlaybackError?(error)
            }
            window.play(url: url, audioEnabled: audioEnabled, subtitlesEnabled: subtitlesEnabled, fit: fit)
            windows[screen] = window
            window.orderFrontRegardless()
        }
    }

    func showSpine(
        skeletonURL: URL,
        atlasURL: URL,
        animation: String = "",
        placement: SpinePlacement,
        interaction: StillwaterInteraction? = nil
    ) {
        activeSpinePlacement = placement
        isPlaybackPaused = false
        let skeletonScoped = skeletonURL.startAccessingSecurityScopedResource()
        let atlasScoped = atlasURL.startAccessingSecurityScopedResource()
        guard FileManager.default.isReadableFile(atPath: skeletonURL.path),
              FileManager.default.isReadableFile(atPath: atlasURL.path)
        else {
            if skeletonScoped { skeletonURL.stopAccessingSecurityScopedResource() }
            if atlasScoped { atlasURL.stopAccessingSecurityScopedResource() }
            onPlaybackError?(CocoaError(.fileReadNoPermission))
            return
        }
        stopActiveAccess()
        activeURLs = [(skeletonURL, skeletonScoped), (atlasURL, atlasScoped)]
        let requestID = UUID()
        pendingSpineLoadID = requestID
        Task { [weak self] in
            await self?.loadSpineWindows(
                skeletonURL: skeletonURL,
                atlasURL: atlasURL,
                placement: placement,
                animation: animation,
                interaction: interaction,
                requestID: requestID
            )
        }
    }

    var playbackPosition: (time: Double, duration: Double)? {
        for window in windows.values {
            if let video = window as? DesktopWallpaperWindow { return video.playbackPosition }
            if let host = window.contentView as? SpineInteractionHostView { return host.playback?.position() }
        }
        return nil
    }

    func seekPlayback(to seconds: Double) {
        for window in windows.values {
            (window as? DesktopWallpaperWindow)?.seek(to: seconds)
            (window.contentView as? SpineInteractionHostView)?.playback?.seek(seconds)
        }
    }

    func updateSpinePlacement(_ placement: SpinePlacement) {
        activeSpinePlacement = placement
        for window in windows.values {
            (window.contentView as? SpinePlacementUpdating)?.updatePlacement(placement)
        }
    }

    func setSpineDebugMode(_ enabled: Bool) {
        spineDebugMode = enabled
        for window in windows.values {
            (window.contentView as? SpineDebugOverlayUpdating)?.setDebugOverlayEnabled(enabled)
        }
    }

    func closeAll() {
        pendingSpineLoadID = nil
        upscaleCancellation?.cancel()
        onUpscaleStatus?(.off)
        windows.values.forEach { $0.close() }
        windows.removeAll()
        stopActiveAccess()
    }

    private func stopActiveAccess() {
        audio.stopAll()
        for access in activeURLs where access.scoped {
            access.url.stopAccessingSecurityScopedResource()
        }
        activeURLs.removeAll()
    }

    private func replaceWindow<Window: NSWindow>(
        for screen: NSScreen,
        with _: Window.Type,
        create: () -> Window
    ) -> Window {
        if let current = windows[screen] as? Window {
            return current
        }
        windows[screen]?.close()
        let window = create()
        windows[screen] = window
        return window
    }
}

extension DesktopWallpaperManager {
    func exportDesktopDebugCapture(to directory: URL) throws -> Bool {
        let displayWindows = NSScreen.screens.compactMap { screen -> (NSScreen, DesktopSpineWindow)? in
            guard let window = windows[screen] as? DesktopSpineWindow else { return nil }
            return (screen, window)
        }
        guard !displayWindows.isEmpty else { return false }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var report = ["index\tscreen\tscreenFrame\twindowFrame\tbackingScale\timage"]
        for (index, item) in displayWindows.enumerated() {
            let (screen, window) = item
            guard let content = window.contentView else { continue }
            let imageName = "display-\(index + 1).png"
            try SpinePreviewCapture.export(view: content, to: directory.appendingPathComponent(imageName))
            report.append([
                String(index + 1),
                screen.localizedName,
                NSStringFromRect(screen.frame),
                NSStringFromRect(window.frame),
                String(describing: screen.backingScaleFactor),
                imageName
            ].joined(separator: "\t"))
        }
        try report.joined(separator: "\n").write(
            to: directory.appendingPathComponent("display-layout.txt"),
            atomically: true,
            encoding: .utf8
        )
        return report.count > 1
    }

    /// Resolves several atlases in order; the shared progress covers all of them.
    /// Deletes superseded temporary pages, then publishes whether upscaling was applied.
    func finishUpscale(_ resolutions: [SpineAtlasUpscaler.Resolution], mode: SpineUpscaleMode) {
        SpineAtlasUpscaler.removeTemporaryFiles(keeping: resolutions.map(\.url))
        guard let failure = resolutions.compactMap(\.failure).first else {
            onUpscaleStatus?(mode == .off ? .off : .applied(mode.displayName))
            return
        }
        onUpscaleStatus?(.failed(failure))
        onPlaybackError?(NSError(
            domain: "Stillwater.Upscale",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Upscaling failed, so the original resolution is shown: \(failure)"]
        ))
    }
}

extension DesktopWallpaperManager {
    // swiftlint:disable:next function_parameter_count
    private func loadSpineWindows(
        skeletonURL: URL,
        atlasURL: URL,
        placement: SpinePlacement,
        animation: String,
        interaction: StillwaterInteraction?,
        requestID: UUID
    ) async {
        var runtimeVersion: String?
        do {
            let adapter = try SpineRuntimeRegistry.adapter(for: skeletonURL)
            runtimeVersion = adapter.runtimeVersion
            let request = SpineWindowRequest(
                adapter: adapter,
                skeletonURL: skeletonURL,
                placement: placement,
                animation: animation,
                interaction: interaction,
                requestID: requestID
            )
            // Only the desktop window uses upscaled pages; previews and thumbnails stay small and cheap.
            // The background skeleton, when there is one, gets the same treatment.
            let backgroundAtlas = interaction?.backgroundFiles(besides: skeletonURL)?.atlas
            let atlasURLs = [atlasURL] + [backgroundAtlas].compactMap { $0 }
            let cached = cachedUpscale(for: atlasURLs)
            if SpineRenderingSettings.upscaleMode != .off, cached == nil {
                // Show the original pages right away; they are swapped for upscaled ones when ready.
                guard let original = try await makeSpineWindows(request, atlasURL: atlasURL) else { return }
                installSpineWindows(original)
            }
            // The same source with another animation reuses the pages that are already upscaled.
            let (resolutions, upscaleMode) = if let cached {
                (cached, SpineRenderingSettings.upscaleMode)
            } else {
                await resolveDisplayAtlases(atlasURLs) { [weak self] index, url in
                    Task { @MainActor in await self?.showIntermediateUpscale(request, index: index, url: url) }
                }
            }
            if resolutions.contains(where: \.wasCancelled) { return }
            rememberUpscale(resolutions, for: atlasURLs, mode: upscaleMode)
            guard let created = try await makeSpineWindows(
                request,
                atlasURL: resolutions[0].url,
                backgroundAtlasURL: resolutions.count > 1 ? resolutions[1].url : nil
            ) else { return }
            installSpineWindows(created)
            pendingSpineLoadID = nil
            finishUpscale(resolutions, mode: upscaleMode)
        } catch {
            guard pendingSpineLoadID == requestID else { return }
            pendingSpineLoadID = nil
            onUpscaleStatus?(.off)
            onPlaybackError?(
                SpineFileDiagnostics.logLoadFailure(
                    error,
                    skeletonURL: skeletonURL,
                    atlasURL: atlasURL,
                    runtimeVersion: runtimeVersion
                )
            )
        }
    }

    func updateVideoFit(_ fit: VideoFit) {
        for window in windows.values {
            (window as? DesktopWallpaperWindow)?.setFit(fit)
        }
    }

    /// Hides the wallpaper windows and silences them, or shows them again the way they were.
    func setHiddenByBossKey(_ hidden: Bool) {
        if hidden {
            pausedBeforeBossKey = isPlaybackPaused
            setPlaybackPaused(true)
            windows.values.forEach { $0.orderOut(nil) }
        } else {
            windows.values.forEach { $0.orderFrontRegardless() }
            setPlaybackPaused(pausedBeforeBossKey)
        }
    }

    /// Pauses or resumes the video or Spine animation on every display.
    func setPlaybackPaused(_ paused: Bool) {
        isPlaybackPaused = paused
        audio.setPaused(paused)
        applyPlaybackPause()
    }

    private func applyPlaybackPause() {
        for window in windows.values {
            (window as? DesktopWallpaperWindow)?.setPaused(isPlaybackPaused)
            (window.contentView as? SpineInteractionHostView)?.setPlaybackPaused(isPlaybackPaused)
        }
    }

    struct SpineWindowRequest {
        let adapter: SpineRuntimeAdapter
        let skeletonURL: URL
        let placement: SpinePlacement
        let animation: String
        let interaction: StillwaterInteraction?
        let requestID: UUID
    }

    /// Builds one window per screen, or returns nil when a newer request has superseded this one.
    func makeSpineWindows(
        _ request: SpineWindowRequest,
        atlasURL: URL,
        backgroundAtlasURL: URL? = nil
    ) async throws -> [NSScreen: DesktopSpineWindow]? {
        // The files are read once; every display gets its own scene, camera and view from the same assets.
        let assets = try await request.adapter.loadAssets(
            atlasURL: atlasURL,
            skeletonURL: request.skeletonURL,
            interaction: request.interaction,
            backgroundAtlasURL: backgroundAtlasURL
        )
        guard pendingSpineLoadID == request.requestID else { return nil }
        var created: [NSScreen: DesktopSpineWindow] = [:]
        for screen in NSScreen.screens {
            let runtimeView = try request.adapter.makeView(
                assets: assets,
                skeletonURL: request.skeletonURL,
                placement: request.placement,
                viewportSize: screen.frame.size,
                animation: request.animation,
                showsPointerMarker: spineDebugMode,
                debugOverlayEnabled: spineDebugMode,
                interaction: request.interaction,
                audio: audio
            )
            let window = DesktopSpineWindow(screen: screen, content: runtimeView.view)
            window.ignoresMouseEvents = true
            created[screen] = window
        }
        return created
    }

    func installSpineWindows(_ created: [NSScreen: DesktopSpineWindow]) {
        let previous = windows
        windows = created
        applyPlaybackPause()
        updateCoverageSettings()
        created.values.forEach { $0.orderFrontRegardless() }
        // Keep the old windows underneath until the new view has drawn, or the desktop flashes through.
        Self.closeWhenDrawn(previous: Array(previous.values), replacement: Array(created.values))
    }
}
