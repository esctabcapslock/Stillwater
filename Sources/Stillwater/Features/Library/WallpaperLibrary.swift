import AppKit
import AVFoundation
import Foundation
import UniformTypeIdentifiers

// swiftlint:disable file_length
enum WallpaperKind: String, Codable {
    case video
    case spine
    case interactionSpine = "interaction_spine"

    var isSpine: Bool { self != .video }

    var displayName: String {
        switch self {
        case .video: String(localized: "Video")
        case .spine: String(localized: "Spine")
        case .interactionSpine: String(localized: "Interaction Spine")
        }
    }
}

struct SpineAnimationPlacement: Codable, Equatable {
    var scale = 1.0
    var offsetX = 0.0
    var offsetY = 0.0
}

struct Wallpaper: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var bookmark: Data
    var addedAt: Date
    var kind: WallpaperKind = .video
    var atlasBookmark: Data?
    var interactionBookmark: Data?
    var audioEnabled = false
    var subtitlesEnabled = false
    var videoFit = VideoFit.fill
    var spineScale = 1.0
    var spineOffsetX = 0.0
    var spineOffsetY = 0.0
    var spinePlacementsByAnimation: [String: SpineAnimationPlacement] = [:]
    var spineAnimation = ""
    var spineAnimations: [SpineAnimationInfo] = []
    var spineSupportsPointerInteraction = false
    var spineInteractionTargetBone: String?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case bookmark
        case addedAt
        case kind
        case atlasBookmark
        case interactionBookmark
        case audioEnabled
        case subtitlesEnabled
        case videoFit
        case spineScale
        case spineOffsetX
        case spineOffsetY
        case spinePlacementsByAnimation
        case spineAnimation
        case spineAnimations
        case spineSupportsPointerInteraction
        case spineInteractionTargetBone
    }

    init(url: URL) throws {
        id = UUID()
        title = url.deletingPathExtension().lastPathComponent
        bookmark = Self.pathData(for: url)
        addedAt = .now
    }

    init(localVideoURL: URL) throws {
        id = UUID()
        title = localVideoURL.deletingPathExtension().lastPathComponent
        bookmark = Self.pathData(for: localVideoURL)
        addedAt = .now
    }

    init(skeletonURL: URL, atlasURL: URL, interactionURL: URL? = nil) throws {
        id = UUID()
        title = skeletonURL.deletingPathExtension().lastPathComponent
        kind = interactionURL == nil ? .spine : .interactionSpine
        bookmark = Self.pathData(for: skeletonURL)
        atlasBookmark = Self.pathData(for: atlasURL)
        interactionBookmark = interactionURL.map(Self.pathData(for:))
        addedAt = .now
    }

    private static func pathData(for url: URL) -> Data { Data(url.standardizedFileURL.path.utf8) }

    static func makeProfileBookmark(for url: URL) throws -> Data { pathData(for: url) }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        bookmark = try container.decode(Data.self, forKey: .bookmark)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        kind = try container.decodeIfPresent(WallpaperKind.self, forKey: .kind) ?? .video
        atlasBookmark = try container.decodeIfPresent(Data.self, forKey: .atlasBookmark)
        interactionBookmark = try container.decodeIfPresent(Data.self, forKey: .interactionBookmark)
        audioEnabled = try container.decodeIfPresent(Bool.self, forKey: .audioEnabled) ?? false
        subtitlesEnabled = try container.decodeIfPresent(Bool.self, forKey: .subtitlesEnabled) ?? false
        videoFit = try container.decodeIfPresent(VideoFit.self, forKey: .videoFit) ?? .fill
        spineScale = try container.decodeIfPresent(Double.self, forKey: .spineScale) ?? 1
        spineOffsetX = try container.decodeIfPresent(Double.self, forKey: .spineOffsetX) ?? 0
        spineOffsetY = try container.decodeIfPresent(Double.self, forKey: .spineOffsetY) ?? 0
        spineAnimation = try container.decodeIfPresent(String.self, forKey: .spineAnimation) ?? ""
        spinePlacementsByAnimation = try container.decodeIfPresent(
            [String: SpineAnimationPlacement].self,
            forKey: .spinePlacementsByAnimation
        ) ?? [:]
        if spinePlacementsByAnimation.isEmpty, !spineAnimation.isEmpty {
            spinePlacementsByAnimation[spineAnimation] = SpineAnimationPlacement(
                scale: spineScale,
                offsetX: spineOffsetX,
                offsetY: spineOffsetY
            )
        }
        if let animations = try? container.decode([SpineAnimationInfo].self, forKey: .spineAnimations) {
            spineAnimations = animations
        } else if let legacyNames = try? container.decode([String].self, forKey: .spineAnimations) {
            spineAnimations = legacyNames.map { SpineAnimationInfo(name: $0, duration: 0) }
        } else {
            spineAnimations = []
        }
        spineSupportsPointerInteraction = try container.decodeIfPresent(
            Bool.self,
            forKey: .spineSupportsPointerInteraction
        ) ?? false
        spineInteractionTargetBone = try container.decodeIfPresent(String.self, forKey: .spineInteractionTargetBone)
    }

    func spinePlacement(for animation: String) -> SpineAnimationPlacement {
        spinePlacementsByAnimation[animation] ?? SpineAnimationPlacement()
    }

    var selectedSpineAnimation: String {
        spineAnimation.isEmpty ? spineAnimations.first?.name ?? "" : spineAnimation
    }
}

@MainActor
// swiftlint:disable:next type_body_length
final class WallpaperLibrary: ObservableObject {
    @Published private(set) var randomWallpaperEnabled =
        UserDefaults.standard.bool(forKey: "Stillwater.randomWallpaperEnabled")
    private static let randomWallpaperDelayKey = "Stillwater.randomWallpaperDelay"
    static let randomWallpaperDelays = [0, 15, 30, 60, 120, 300, 600]
    @Published private(set) var randomWallpaperDelay =
        UserDefaults.standard.object(forKey: randomWallpaperDelayKey) as? Int ?? 60

    func setRandomWallpaperDelay(_ seconds: Int) {
        guard Self.randomWallpaperDelays.contains(seconds) else { return }
        randomWallpaperDelay = seconds
        UserDefaults.standard.set(seconds, forKey: Self.randomWallpaperDelayKey)
    }

    private var randomWallpaperTask: Task<Void, Never>?
    private var wallpaperCoveredSince: ContinuousClock.Instant?
    private var didRotateWhileCovered = false

    @Published private(set) var wallpapers: [Wallpaper] = []
    @Published private(set) var activeWallpaperID: UUID? {
        didSet {
            // Remember the last applied wallpaper so the next launch restores it.
            if let id = activeWallpaperID { UserDefaults.standard.set(id.uuidString, forKey: Self.lastAppliedKey) }
        }
    }

    @Published private(set) var isSpineDragging = false
    @Published private(set) var spineInteractionEnabled =
        UserDefaults.standard.object(forKey: "Stillwater.spineInteractionEnabled") as? Bool ?? false
    @Published private(set) var spineDebugMode = UserDefaults.standard.bool(forKey: "Stillwater.spineDebugMode")
    @Published private(set) var spineAntialiasingEnabled = SpineRenderingSettings.antialiasingEnabled
    @Published private(set) var spineUpscaleMode = SpineRenderingSettings.upscaleMode
    @Published private(set) var spineUpscaleStatus = SpineUpscaleStatus.off
    @Published private(set) var thumbnailGeneration = 0
    /// Entries whose files are gone and that the person has not yet decided on.
    @Published private(set) var missingWallpapers: [Wallpaper] = []
    @Published private(set) var spineFrameRate = SpineRenderingSettings.frameRate
    @Published private(set) var spineUpscaleComputeUnits = SpineRenderingSettings.upscaleComputeUnits
    @Published private(set) var spineCoverageLimitEnabled = SpineRenderingSettings.coverageLimitEnabled
    @Published private(set) var spineCoverageThreshold = SpineRenderingSettings.coverageThreshold
    @Published private(set) var spineCoverageFrameRate = SpineRenderingSettings.coverageFrameRate
    @Published private(set) var spineUpscaleBatchSize = SpineRenderingSettings.upscaleBatchSize
    @Published private(set) var spineUpscaleProgressive = SpineRenderingSettings.upscaleProgressive
    @Published private(set) var lockScreenVideoEnabled = UserDefaults.standard.bool(forKey: lockScreenVideoKey)
    @Published private(set) var lockScreenStatus = LockScreenStatus.off
    /// True while the boss key has hidden the wallpaper and the lock screen video.
    @Published var isBossKeyActive = false
    private(set) lazy var bossKeyMonitor = BossKeyMonitor { [weak self] in self?.toggleBossKey() }
    @Published var errorMessage: String?

    private let storageURL: URL
    let desktopManager = DesktopWallpaperManager()
    private static let lockScreenVideoKey = "Stillwater.lockScreenVideo"
    private let lockScreenService = LockScreenVideoService()
    private var lockScreenTask: Task<Void, Never>?
    private var lockScreenStartedAt = Date()
    private var lockScreenKey: String?
    private var isWaitingForUpscale = false
    private var didStart = false
    private var spinePreviewCache: [UUID: NSView] = [:]
    private let thumbnailService = SpineThumbnailService()
    private var forcedDebugPreviewIDs = Set<UUID>()
    private var temporaryCaptureWallpaperIDs = Set<UUID>()

    init() {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        let directory = support.appendingPathComponent("Stillwater", isDirectory: true)
        storageURL = directory.appendingPathComponent("Library.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        desktopManager.setSpineDebugMode(spineDebugMode)
        refreshBossKey()
        desktopManager.onUpscaleStatus = { [weak self] status in
            self?.spineUpscaleStatus = status
            self?.upscaleStatusChanged(status)
        }
        desktopManager.onPlaybackError = { [weak self] error in
            if let diagnostic = error as? SpineDiagnosticError {
                self?.errorMessage = diagnostic.userFacingMessage
            } else {
                self?.errorMessage = error.localizedDescription
            }
        }
        desktopManager.onInteractionStateChange = { [weak self] isDragging in
            self?.isSpineDragging = isDragging
        }
        desktopManager.onDesktopPointerChange = { [weak self] position in
            guard let self,
                  let activeWallpaperID,
                  let preview = spinePreviewCache[activeWallpaperID] as? SpineDesktopPointerMarkerUpdating
            else { return }
            preview.updateDesktopPointerMarker(at: position)
        }
        if !Self.isDesktopSampleCaptureProcess {
            load()
        }
        desktopManager.setSpineInteractionEnabled(spineInteractionEnabled)
    }

    private func observeUpscaleModelRemoval() {
        UpscaleModelStore.shared.onRemove = { [weak self] id in
            guard let self, spineUpscaleMode == .model(id) else { return }
            setSpineUpscaleMode(.off)
        }
    }

    /// Loads a sample folder as a temporary wallpaper on its idle pose; returns false when it cannot be loaded.
    private func applyDesktopCaptureSample(from sampleDirectory: URL) -> Bool {
        do {
            var wallpaper = try makeInteractionWallpaper(from: sampleDirectory)
            if let idleAnimation = idleAnimationName(for: wallpaper) {
                wallpaper.spineAnimation = idleAnimation
            }
            temporaryCaptureWallpaperIDs.insert(wallpaper.id)
            wallpapers.insert(wallpaper, at: 0)
            apply(wallpaper)
            return true
        } catch {
            NSLog("Desktop capture sample could not be loaded: %@", String(reflecting: error))
            return false
        }
    }

    private func idleAnimationName(for wallpaper: Wallpaper) -> String? {
        guard let profileBookmark = wallpaper.interactionBookmark,
              let profileURL = try? resolveBookmark(profileBookmark),
              let profile = try? StillwaterInteraction.load(from: profileURL)
        else { return nil }
        return profile.idleAnimationName
    }

    private static let lastAppliedKey = "Stillwater.lastAppliedWallpaperID"

    /// The wallpaper applied last time, or the newest one when nothing was remembered.
    private var startupWallpaper: Wallpaper? {
        let remembered = UserDefaults.standard.string(forKey: Self.lastAppliedKey).flatMap(UUID.init(uuidString:))
        let available = wallpapers.filter { !isSourceMissing($0) }
        return available.first { $0.id == remembered } ?? available.first
    }

    // MARK: - Missing files

    private static let keptMissingKey = "Stillwater.keptMissingWallpapers"

    /// True when a file the wallpaper plays can no longer be found.
    func isSourceMissing(_ wallpaper: Wallpaper) -> Bool {
        func gone(_ bookmark: Data?) -> Bool {
            guard let bookmark else { return false }
            guard let url = try? resolveBookmark(bookmark) else { return true }
            return !FileManager.default.fileExists(atPath: url.path)
        }
        return gone(wallpaper.bookmark) || (wallpaper.kind.isSpine && gone(wallpaper.atlasBookmark))
    }

    /// Lists the entries with missing files that nobody has chosen to keep yet.
    private func scanForMissingWallpapers() {
        let defaults = UserDefaults.standard
        let kept = Set((defaults.stringArray(forKey: Self.keptMissingKey) ?? []).compactMap(UUID.init(uuidString:)))
        let missing = wallpapers.filter { !temporaryCaptureWallpaperIDs.contains($0.id) && isSourceMissing($0) }
        // A kept entry whose files came back is asked about again if they ever go missing later.
        let stillKept = kept.intersection(missing.map(\.id))
        defaults.set(stillKept.map(\.uuidString), forKey: Self.keptMissingKey)
        missingWallpapers = missing.filter { !stillKept.contains($0.id) }
    }

    /// Removes the chosen entries and keeps the other missing ones, which are not asked about again.
    func resolveMissingWallpapers(removing ids: Set<UUID>) {
        let defaults = UserDefaults.standard
        let keptNow = missingWallpapers.map(\.id).filter { !ids.contains($0) }
        let kept = Set((defaults.stringArray(forKey: Self.keptMissingKey) ?? []).compactMap(UUID.init(uuidString:)))
        defaults.set(kept.union(keptNow).map(\.uuidString), forKey: Self.keptMissingKey)
        missingWallpapers = []
        for wallpaper in wallpapers where ids.contains(wallpaper.id) { remove(wallpaper) }
        if activeWallpaperID == nil, let startup = startupWallpaper { apply(startup) }
    }

    func startIfNeeded() {
        guard !didStart else { return }
        didStart = true
        observeUpscaleModelRemoval()
        SpineThumbnailStore.removeOrphans(keeping: Set(wallpapers.map(\.id)))
        SpineAtlasUpscaler.removeTemporaryFiles()
        if let captureDirectory = Self.batchCaptureDirectoryFromArguments() {
            let sampleDirectories = Self.batchCaptureSampleDirectoriesFromArguments()
            Task { @MainActor [weak self] in
                await self?.exportInteractionPreviewBatch(
                    to: captureDirectory,
                    sampleDirectories: sampleDirectories
                )
            }
            return
        }
        if let captureRequest = Self.sampleCaptureRequestFromArguments() {
            Task { @MainActor [weak self] in
                await self?.exportInteractionSamples(
                    [captureRequest.sampleDirectory],
                    to: captureRequest.outputURL.deletingLastPathComponent(),
                    outputURLs: [captureRequest.outputURL]
                )
            }
            return
        }
        if let captureDirectory = Self.desktopCaptureDirectoryFromArguments() {
            if let sampleDirectory = Self.desktopCaptureSampleDirectoryFromArguments() {
                guard applyDesktopCaptureSample(from: sampleDirectory) else {
                    NSApplication.shared.terminate(nil)
                    return
                }
            } else if let startup = startupWallpaper {
                apply(startup)
            }
            Task { @MainActor [weak self] in
                await self?.exportDesktopCaptureWhenReady(to: captureDirectory)
            }
            return
        }
        scanForMissingWallpapers()
        updateRandomWallpaperTask()
        if let startup = startupWallpaper {
            apply(startup)
        }
        if let captureURL = Self.captureOutputURLFromArguments() {
            Task { @MainActor [weak self] in
                await self?.exportPreviewCaptureWhenReady(to: captureURL)
            }
        }
    }

    func exportDebugCapture() {
        guard let wallpaper = debugCaptureTarget else {
            errorMessage = "Apply a Spine wallpaper before exporting a debug capture."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(wallpaper.title)-Debug.png"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await self?.exportPreviewCapture(wallpaperID: wallpaper.id, to: url)
            }
        }
    }

    private func exportPreviewCaptureWhenReady(to url: URL) async {
        writeCaptureStatus("Waiting for a rendered Spine preview.", to: url)
        for _ in 0 ..< 120 {
            if let wallpaper = debugCaptureTarget {
                writeCaptureStatus("Capturing preview: \(wallpaper.title)", to: url)
                let succeeded = await exportPreviewCapture(wallpaperID: wallpaper.id, to: url)
                writeCaptureStatus(
                    succeeded ? "Capture exported." : "Capture failed.",
                    to: url
                )
                NSApplication.shared.terminate(nil)
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        errorMessage = "Timed out waiting for the Spine preview before capture."
        writeCaptureStatus("No rendered Spine preview became available.", to: url)
        NSLog("Debug preview export failed: preview view did not become ready")
        NSApplication.shared.terminate(nil)
    }

    private func exportDesktopCaptureWhenReady(to directory: URL) async {
        let statusURL = directory.appendingPathComponent("desktop-capture")
        writeCaptureStatus("Waiting for rendered desktop wallpaper windows.", to: statusURL)
        if Self.isDesktopSampleCaptureProcess {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        for _ in 0 ..< 120 {
            do {
                if try desktopManager.exportDesktopDebugCapture(to: directory) {
                    writeCaptureStatus("Desktop capture exported.", to: statusURL)
                    NSLog("Desktop debug capture exported: %@", directory.path)
                    NSApplication.shared.terminate(nil)
                    return
                }
            } catch {
                if case SpinePreviewCapture.CaptureError.metalFrameUnavailable = error {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                writeCaptureStatus("Desktop capture failed: \(String(reflecting: error))", to: statusURL)
                NSLog("Desktop debug capture failed: %@", String(reflecting: error))
                errorMessage = error.localizedDescription
                NSApplication.shared.terminate(nil)
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        writeCaptureStatus("Capture timed out: no live Spine wallpaper windows became ready.", to: statusURL)
        NSLog("Desktop debug capture failed: no live Spine wallpaper windows became ready")
        NSApplication.shared.terminate(nil)
    }

    private func exportInteractionPreviewBatch(to directory: URL, sampleDirectories: [URL]?) async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let candidates = sampleDirectories ?? interactionBatchCandidates()
            let outputs = candidates.map {
                directory.appendingPathComponent(Self.safeCaptureFileName($0.lastPathComponent) + ".png")
            }
            await exportInteractionSamples(candidates, to: directory, outputURLs: outputs)
        } catch {
            NSLog("Interaction preview batch failed: %@", String(reflecting: error))
            NSApplication.shared.terminate(nil)
        }
    }

    private func exportInteractionSamples(
        _ sampleDirectories: [URL],
        to outputDirectory: URL,
        outputURLs: [URL]
    ) async {
        var results: [String] = []
        for (index, directory) in sampleDirectories.enumerated() where outputURLs.indices.contains(index) {
            await results.append(exportInteractionSample(from: directory, to: outputURLs[index]))
        }
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try? results.joined(separator: "\n").write(
            to: outputDirectory.appendingPathComponent("manifest.txt"),
            atomically: true,
            encoding: .utf8
        )
        NSLog("Interaction preview batch exported: %@", outputDirectory.path)
        NSApplication.shared.terminate(nil)
    }

    private func exportInteractionSample(from directory: URL, to outputURL: URL) async -> String {
        do {
            var wallpaper = try makeInteractionWallpaper(from: directory)
            let profileURL = wallpaper.interactionBookmark.flatMap { try? resolveBookmark($0) }
            let profile = profileURL.flatMap { try? StillwaterInteraction.load(from: $0) }
            let idleAnimation = profile?.idleAnimationName
            if let idleAnimation {
                wallpaper.spineAnimation = idleAnimation
            }
            temporaryCaptureWallpaperIDs.insert(wallpaper.id)
            forcedDebugPreviewIDs.insert(wallpaper.id)
            wallpapers.insert(wallpaper, at: 0)
            activeWallpaperID = wallpaper.id
            let captured = await exportPreviewCapture(wallpaperID: wallpaper.id, to: outputURL)
            spinePreviewCache.removeValue(forKey: wallpaper.id)
            forcedDebugPreviewIDs.remove(wallpaper.id)
            temporaryCaptureWallpaperIDs.remove(wallpaper.id)
            wallpapers.removeAll { $0.id == wallpaper.id }
            activeWallpaperID = nil
            try? await Task.sleep(nanoseconds: 250_000_000)
            return "\(wallpaper.title): \(captured ? "exported" : "preview unavailable")"
        } catch {
            return "\(directory.lastPathComponent): \(String(reflecting: error))"
        }
    }

    private func makeInteractionWallpaper(from directory: URL) throws -> Wallpaper {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard let skeletonURL = files.first(where: { $0.pathExtension.lowercased() == "skel" }),
              let atlasURL = files.first(where: {
                  $0.pathExtension.lowercased() == "atlas"
                      && $0.deletingPathExtension().lastPathComponent
                      == skeletonURL.deletingPathExtension().lastPathComponent
              }),
              let profileURL = InteractionDiscovery.find(for: skeletonURL)
        else { throw CocoaError(.fileReadCorruptFile) }
        return try Wallpaper(skeletonURL: skeletonURL, atlasURL: atlasURL, interactionURL: profileURL)
    }

    private static func safeCaptureFileName(_ title: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let result = title.unicodeScalars.map { allowed.contains($0) ? String($0) : "_" }.joined()
        return result.isEmpty ? "interaction-preview" : result
    }

    private func interactionBatchCandidates() -> [URL] {
        let sampleRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("data/stillwater", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: sampleRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []

        var samples: [URL] = []
        let firstInteraction = wallpapers.first(where: { $0.kind == .interactionSpine })
        let firstSkeleton = firstInteraction.flatMap { try? resolveBookmark($0.bookmark) }
        if let firstSkeleton {
            samples.append(firstSkeleton.deletingLastPathComponent().standardizedFileURL)
        }
        var seen = Set(samples.map(\.path))
        for folder in folders {
            guard let files = try? FileManager.default.contentsOfDirectory(
                      at: folder,
                      includingPropertiesForKeys: nil
                  ),
                  let skeletonURL = files.first(where: { $0.pathExtension.lowercased() == "skel" }),
                  files.contains(where: {
                      $0.pathExtension.lowercased() == "atlas"
                          && $0.deletingPathExtension().lastPathComponent
                          == skeletonURL.deletingPathExtension().lastPathComponent
                  }),
                  InteractionDiscovery.find(for: skeletonURL) != nil,
                  seen.insert(folder.standardizedFileURL.path).inserted else { continue }
            samples.append(folder)
            if samples.count == 5 { return samples }
        }

        for wallpaper in wallpapers where wallpaper.kind == .interactionSpine {
            guard let skeletonURL = try? resolveBookmark(wallpaper.bookmark) else { continue }
            let folder = skeletonURL.deletingLastPathComponent().standardizedFileURL
            guard seen.insert(folder.path).inserted else { continue }
            samples.append(folder)
            if samples.count == 5 { break }
        }
        return samples
    }

    private var debugCaptureTarget: Wallpaper? {
        let active = wallpapers.first { $0.id == activeWallpaperID }
        if let active, active.kind.isSpine { return active }
        return wallpapers.first { $0.kind.isSpine }
    }

    private func exportPreviewCapture(wallpaperID: UUID, to url: URL) async -> Bool {
        let hadLivePreview = spinePreviewCache[wallpaperID] != nil
        guard let wallpaper = wallpapers.first(where: { $0.id == wallpaperID }),
              let view = await spinePreviewView(for: wallpaper)
        else {
            errorMessage = "The Spine preview is not ready to capture."
            return false
        }
        // Previews are no longer kept alive in the library, so render one offscreen at screen size.
        let screenSize = NSScreen.main?.frame.size ?? CGSize(width: 1280, height: 720)
        let window = view.window == nil ? SpinePreviewCapture.hostOffscreen(view, size: screenSize) : nil
        defer {
            if let window {
                window.contentView = nil
                window.close()
                if !hadLivePreview { spinePreviewCache.removeValue(forKey: wallpaperID) }
            }
        }
        try? await Task.sleep(nanoseconds: 900_000_000)
        do {
            try SpinePreviewCapture.export(view: view, to: url)
            print("Debug preview exported: \(url.path)")
        } catch {
            errorMessage = error.localizedDescription
            NSLog("Debug preview export failed: %@", String(reflecting: error))
            return false
        }
        return true
    }

    private func writeCaptureStatus(_ status: String, to captureURL: URL) {
        let statusURL = captureURL.appendingPathExtension("status")
        try? Data(status.utf8).write(to: statusURL, options: .atomic)
    }

    private static func captureOutputURLFromArguments() -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-debug-capture"),
              arguments.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: arguments[index + 1])
    }

    private static func desktopCaptureDirectoryFromArguments() -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-desktop-capture"),
              arguments.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    private static var isDesktopSampleCaptureProcess: Bool {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-desktop-capture") else { return false }
        return arguments.indices.contains(index + 2)
    }

    private static func desktopCaptureSampleDirectoryFromArguments() -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-desktop-capture"),
              arguments.indices.contains(index + 2) else { return nil }
        return URL(fileURLWithPath: arguments[index + 2], isDirectory: true)
    }

    private static func batchCaptureDirectoryFromArguments() -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-interaction-preview-batch"),
              arguments.indices.contains(index + 1) else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    private static func batchCaptureSampleDirectoriesFromArguments() -> [URL]? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-interaction-preview-batch"),
              arguments.indices.contains(index + 2) else { return nil }
        return arguments.dropFirst(index + 2).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private static func sampleCaptureRequestFromArguments() -> (sampleDirectory: URL, outputURL: URL)? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--export-interaction-sample"),
              arguments.indices.contains(index + 2) else { return nil }
        return (
            URL(fileURLWithPath: arguments[index + 1], isDirectory: true),
            URL(fileURLWithPath: arguments[index + 2])
        )
    }

    func importWallpaper() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        addVideos(panel.urls)
    }

    private func addVideos(_ urls: [URL]) {
        let playableTypes = Set(AVURLAsset.audiovisualTypes().map(\.rawValue))
        var unsupported: [String] = []
        var duplicates: [String] = []
        defer {
            if !unsupported.isEmpty {
                errorMessage = "macOS cannot play \(unsupported.joined(separator: ", ")). "
                    + "Convert to MP4 (H.264 or HEVC) and add it again."
            } else if !duplicates.isEmpty, errorMessage == nil {
                errorMessage = Self.alreadyInLibraryMessage(duplicates)
            }
        }
        for url in urls {
            guard UTType(filenameExtension: url.pathExtension).map({ playableTypes.contains($0.identifier) }) ?? false
            else {
                unsupported.append(url.lastPathComponent)
                continue
            }
            do {
                let wallpaper = try Wallpaper(url: url)
                guard !wallpapers.contains(where: { existing in
                    guard !existing.kind.isSpine,
                          let existingURL = try? resolveBookmark(existing.bookmark)
                    else { return false }
                    return existingURL.standardizedFileURL.path == url.standardizedFileURL.path
                }) else {
                    duplicates.append(url.lastPathComponent)
                    continue
                }
                wallpapers.insert(wallpaper, at: 0)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        save()
    }

    func importSpine() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "skel") ?? .data]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        addSpineSkeletons(panel.urls)
    }

    private static func alreadyInLibraryMessage(_ names: [String]) -> String {
        "Already in the library: \(names.joined(separator: ", "))."
    }

    private func addSpineSkeletons(_ urls: [URL]) {
        var duplicates: [String] = []
        defer {
            if !duplicates.isEmpty, errorMessage == nil {
                errorMessage = Self.alreadyInLibraryMessage(duplicates)
            }
        }
        for skeletonURL in urls {
            do {
                let folder = skeletonURL.deletingLastPathComponent()
                let expectedAtlas = skeletonURL.deletingPathExtension().appendingPathExtension("atlas")
                let atlasURL: URL? = if FileManager.default.fileExists(atPath: expectedAtlas.path) {
                    expectedAtlas
                } else {
                    try? FileManager.default.contentsOfDirectory(
                        at: folder,
                        includingPropertiesForKeys: nil
                    ).first { $0.pathExtension.lowercased() == "atlas" }
                }
                guard let atlasURL else {
                    errorMessage = "No .atlas file was found beside \(skeletonURL.lastPathComponent)."
                    continue
                }
                let profileURL = InteractionDiscovery.find(for: skeletonURL)
                let wallpaper = try Wallpaper(
                    skeletonURL: skeletonURL,
                    atlasURL: atlasURL,
                    interactionURL: profileURL
                )
                guard !isDuplicateSpine(sourceURL: skeletonURL) else {
                    duplicates.append(skeletonURL.deletingPathExtension().lastPathComponent)
                    continue
                }
                wallpapers.insert(wallpaper, at: 0)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        save()
    }

    /// Adds dropped files: videos, `.skel` skeletons, `.atlas` files (their `.skel` is found beside them),
    /// and folders containing any of these. Returns false when nothing importable was dropped.
    @discardableResult
    func importDropped(_ urls: [URL]) -> Bool {
        var videos: [URL] = []
        var skeletons: [URL] = []
        for url in urls {
            for file in Self.droppedFiles(in: url) {
                switch file.pathExtension.lowercased() {
                case "skel":
                    skeletons.append(file)
                case "atlas":
                    let sibling = file.deletingPathExtension().appendingPathExtension("skel")
                    if FileManager.default.fileExists(atPath: sibling.path) { skeletons.append(sibling) }
                default:
                    if UTType(filenameExtension: file.pathExtension)?.conforms(to: .movie) == true {
                        videos.append(file)
                    }
                }
            }
        }
        var seen = Set<String>()
        skeletons = skeletons.filter { seen.insert($0.standardizedFileURL.path).inserted }
        guard !videos.isEmpty || !skeletons.isEmpty else {
            errorMessage = "Drop a video, a .skel file with its .atlas, or a folder that contains them."
            return false
        }
        addVideos(videos)
        addSpineSkeletons(skeletons)
        return true
    }

    private static func droppedFiles(in url: URL) -> [URL] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [] }
        guard isDirectory.boolValue else { return [url] }
        let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )
        return (enumerator?.allObjects as? [URL]) ?? []
    }

    func setLockScreenVideoEnabled(_ enabled: Bool) {
        lockScreenVideoEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.lockScreenVideoKey)
        syncLockScreen()
    }

    private enum LockScreenPreparation {
        case ready(LockScreenContent, key: String)
        case waitingForUpscale
        case unavailable
    }

    /// Re-renders the lock screen video once the desktop has finished upscaling, so it uses the sharper pages.
    private func upscaleStatusChanged(_ status: SpineUpscaleStatus) {
        guard lockScreenVideoEnabled else { return }
        switch status {
        case .applied:
            syncLockScreen()
        case .failed:
            syncLockScreen(allowOriginalPages: true)
        case .off:
            if isWaitingForUpscale { syncLockScreen(allowOriginalPages: true) }
        case .processing:
            break
        }
    }

    /// The pages the desktop draws for `wallpaper`: the upscaled ones when they exist.
    /// `pending` is true when upscaling is on but has not produced them yet.
    private func lockScreenAtlases(
        for wallpaper: Wallpaper, skeleton: URL, atlas: URL
    ) -> (urls: [URL], pending: Bool) {
        let profile = wallpaper.kind == .interactionSpine
            ? ((try? loadInteraction(bookmark: wallpaper.interactionBookmark)) ?? nil)
            : nil
        let background = profile?.backgroundFiles(besides: skeleton)?.atlas
        let originals = [atlas] + [background].compactMap { $0 }
        if let cached = desktopManager.cachedUpscale(for: originals) { return (cached.map(\.url), false) }
        return (originals, SpineRenderingSettings.upscaleMode != .off)
    }

    private func lockScreenPreparation(for wallpaper: Wallpaper, allowOriginalPages: Bool) -> LockScreenPreparation {
        guard wallpaper.kind.isSpine else {
            guard let url = resolvedURL(for: wallpaper) else { return .unavailable }
            return .ready(.video(url), key: Self.fileFingerprint(url))
        }
        guard let atlasBookmark = wallpaper.atlasBookmark,
              let skeletonURL = try? resolveBookmark(wallpaper.bookmark),
              let atlasURL = try? resolveBookmark(atlasBookmark)
        else { return .unavailable }
        let atlases = lockScreenAtlases(for: wallpaper, skeleton: skeletonURL, atlas: atlasURL)
        if atlases.pending, !allowOriginalPages { return .waitingForUpscale }
        let animation = wallpaper.selectedSpineAnimation
        let placement = wallpaper.spinePlacement(for: animation)
        let duration = wallpaper.spineAnimations.first { $0.name == animation }?.duration ?? 0
        let size = LockScreenSpineRenderer.screenPixelSize()
        let parts: [String] = [Self.fileFingerprint(skeletonURL)] + atlases.urls.map(Self.fileFingerprint) + [
            animation, "\(placement.scale)|\(placement.offsetX)|\(placement.offsetY)",
            "\(wallpaper.kind.rawValue)|\(wallpaper.interactionBookmark?.count ?? 0)", "\(size.width)x\(size.height)"
        ]
        let fingerprint = parts.joined(separator: "|")
        let job = LockScreenSpineJob(
            fingerprint: fingerprint,
            animationDuration: duration,
            makeView: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await lockScreenSpineView(for: wallpaper, viewport: size, pages: atlases.urls)
            }
        )
        return .ready(.spine(job), key: fingerprint)
    }

    private static func fileFingerprint(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(values?.fileSize ?? 0)|\(modified)"
    }

    /// A fresh character view placed the way the desktop shows it, for rendering the lock screen video.
    /// `pages` are the atlases to draw with: the character's first, then the background's, if any.
    private func lockScreenSpineView(for wallpaper: Wallpaper, viewport: CGSize, pages: [URL]) async throws -> NSView {
        guard let atlasBookmark = wallpaper.atlasBookmark else { throw CocoaError(.fileReadCorruptFile) }
        let skeletonURL = try resolveBookmark(wallpaper.bookmark)
        let atlasURL = try resolveBookmark(atlasBookmark)
        let skeletonAccess = skeletonURL.startAccessingSecurityScopedResource()
        let atlasAccess = atlasURL.startAccessingSecurityScopedResource()
        defer {
            if skeletonAccess { skeletonURL.stopAccessingSecurityScopedResource() }
            if atlasAccess { atlasURL.stopAccessingSecurityScopedResource() }
        }
        let adapter = try SpineRuntimeRegistry.adapter(for: skeletonURL)
        let interaction = wallpaper.kind == .interactionSpine
            ? try loadInteraction(bookmark: wallpaper.interactionBookmark)
            : nil
        let saved = wallpaper.spinePlacement(for: wallpaper.selectedSpineAnimation)
        let runtimeView = try await adapter.makeView(
            atlasURL: pages.first ?? atlasURL,
            skeletonURL: skeletonURL,
            placement: SpinePlacement(scale: saved.scale, offsetX: saved.offsetX, offsetY: saved.offsetY),
            viewportSize: viewport,
            animation: wallpaper.spineAnimation,
            interaction: interaction,
            backgroundAtlasURL: pages.count > 1 ? pages[1] : nil
        )
        return runtimeView.view
    }

    private func updateLockScreenProgress(_ fraction: Double) {
        guard case .preparing = lockScreenStatus else { return }
        // The first few percent are too noisy to extrapolate from.
        let elapsed = Date().timeIntervalSince(lockScreenStartedAt)
        let remaining = fraction >= 0.05 ? elapsed * (1 - fraction) / fraction : nil
        lockScreenStatus = .preparing(fraction, remaining: remaining)
    }

    /// Brings the lock screen video in line with the active wallpaper and the option. Runs one job at a time.
    /// A Spine wallpaper waits for the desktop's upscaling unless `allowOriginalPages` says to go without it.
    func syncLockScreen(allowOriginalPages: Bool = false) {
        let service = lockScreenService
        guard lockScreenVideoEnabled, !isBossKeyActive,
              let wallpaper = wallpapers.first(where: { $0.id == activeWallpaperID })
        else {
            stopLockScreen(enabled: lockScreenVideoEnabled)
            return
        }
        let preparation = lockScreenPreparation(for: wallpaper, allowOriginalPages: allowOriginalPages)
        guard case let .ready(content, key) = preparation else {
            lockScreenTask?.cancel()
            lockScreenKey = nil
            if case .waitingForUpscale = preparation {
                isWaitingForUpscale = true
                lockScreenStatus = .waitingForUpscale
            } else {
                isWaitingForUpscale = false
                lockScreenStatus = .failed(String(localized: "The wallpaper file is not available."))
            }
            return
        }
        isWaitingForUpscale = false
        // The same picture is already being made or was made; a repeated trigger must not restart the work.
        let fullKey = "\(wallpaper.id)|\(key)"
        if fullKey == lockScreenKey {
            switch lockScreenStatus {
            case .preparing, .ready: return
            default: break
            }
        }
        lockScreenKey = fullKey
        let previous = lockScreenTask
        previous?.cancel()
        lockScreenStatus = .preparing(0, remaining: nil)
        lockScreenStartedAt = Date()
        let source = LockScreenVideoService.Source(id: wallpaper.id, title: wallpaper.title, content: content)
        lockScreenTask = Task { [weak self] in
            await previous?.value
            do {
                let info = try await service.sync(source) { fraction in
                    Task { @MainActor in self?.updateLockScreenProgress(fraction) }
                }
                if !Task.isCancelled { self?.lockScreenStatus = .ready(info) }
            } catch is CancellationError {
                return
            } catch {
                self?.lockScreenStatus = .failed(error.localizedDescription)
            }
        }
    }

    /// Removes the lock screen video: the option is off, or no wallpaper is active.
    func stopLockScreen(enabled: Bool) {
        let previous = lockScreenTask
        previous?.cancel()
        lockScreenKey = nil
        isWaitingForUpscale = false
        lockScreenStatus = enabled ? .noWallpaper : .off
        let service = lockScreenService
        lockScreenTask = Task {
            await previous?.value
            await service.removeAll()
        }
    }

    func setRandomWallpaperEnabled(_ enabled: Bool) {
        guard randomWallpaperEnabled != enabled else { return }
        randomWallpaperEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "Stillwater.randomWallpaperEnabled")
        updateRandomWallpaperTask()
    }

    private func updateRandomWallpaperTask() {
        randomWallpaperTask?.cancel()
        randomWallpaperTask = nil
        wallpaperCoveredSince = nil
        didRotateWhileCovered = false
        guard randomWallpaperEnabled else { return }
        randomWallpaperTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                self?.rotateWallpaperIfCovered()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func rotateWallpaperIfCovered() {
        guard let activeWallpaperID, !isBossKeyActive,
              desktopManager.isWallpaperMostlyCovered()
        else {
            wallpaperCoveredSince = nil
            didRotateWhileCovered = false
            return
        }

        guard !didRotateWhileCovered else { return }
        let now = ContinuousClock.now
        let coveredSince = wallpaperCoveredSince ?? now
        wallpaperCoveredSince = coveredSince
        guard now - coveredSince >= .seconds(randomWallpaperDelay),
              let next = wallpapers.filter({ $0.id != activeWallpaperID && !isSourceMissing($0) }).randomElement()
        else { return }

        didRotateWhileCovered = true
        apply(next)
    }

    func apply(_ wallpaper: Wallpaper) {
        endBossKeyBeforeApplying()
        var resolvedSpineURLs: (skeleton: URL, atlas: URL)?
        do {
            if wallpaper.kind.isSpine {
                guard let atlasBookmark = wallpaper.atlasBookmark else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let skeletonURL = try resolveBookmark(wallpaper.bookmark)
                let atlasURL = try resolveBookmark(atlasBookmark)
                resolvedSpineURLs = (skeletonURL, atlasURL)
                let interaction = wallpaper.kind == .interactionSpine
                    ? try loadInteraction(bookmark: wallpaper.interactionBookmark)
                    : nil
                try SpineFileDiagnostics.validateVersion(at: skeletonURL)
                let saved = wallpaper.spinePlacement(for: wallpaper.selectedSpineAnimation)
                desktopManager.showSpine(
                    skeletonURL: skeletonURL,
                    atlasURL: atlasURL,
                    animation: wallpaper.spineAnimation,
                    placement: SpinePlacement(scale: saved.scale, offsetX: saved.offsetX, offsetY: saved.offsetY),
                    interaction: interaction
                )
            } else {
                let url = try resolveBookmark(wallpaper.bookmark)
                desktopManager.showVideo(
                    at: url,
                    audioEnabled: wallpaper.audioEnabled,
                    subtitlesEnabled: wallpaper.subtitlesEnabled,
                    fit: wallpaper.videoFit
                )
            }
            activeWallpaperID = wallpaper.id
            syncLockScreen()
        } catch {
            if let resolvedSpineURLs {
                let diagnostic = SpineFileDiagnostics.logLoadFailure(
                    error,
                    skeletonURL: resolvedSpineURLs.skeleton,
                    atlasURL: resolvedSpineURLs.atlas
                )
                if let mismatch = error as? SpineVersionMismatch {
                    errorMessage = mismatch.userFacingMessage
                } else {
                    errorMessage = diagnostic.userFacingMessage
                }
            } else {
                errorMessage = "Could not access \(wallpaper.title): \(error.localizedDescription)"
            }
        }
    }

    func updateSettings(for wallpaper: Wallpaper, audioEnabled: Bool? = nil, subtitlesEnabled: Bool? = nil) {
        guard let index = wallpapers.firstIndex(where: { $0.id == wallpaper.id }) else { return }
        if let audioEnabled {
            wallpapers[index].audioEnabled = audioEnabled
        }
        if let subtitlesEnabled {
            wallpapers[index].subtitlesEnabled = subtitlesEnabled
        }
        save()
        if activeWallpaperID == wallpaper.id {
            apply(wallpapers[index])
        }
    }

    var playbackPosition: PlaybackPosition? { desktopManager.playbackPosition }

    /// Feeds the playback bar. It is separate from this object, so its ticks do not redraw the library window.
    private(set) lazy var playbackClock = PlaybackClock(
        read: { [weak self] in self?.desktopManager.playbackPosition },
        paused: { [weak self] in self?.desktopManager.isPlaybackPaused ?? false }
    )

    func seekPlayback(to seconds: Double) {
        desktopManager.seekPlayback(to: seconds)
        playbackClock.jump(to: seconds)
    }

    var isPlaybackPaused: Bool { desktopManager.isPlaybackPaused }

    func setPlaybackPaused(_ paused: Bool) {
        desktopManager.setPlaybackPaused(paused)
        playbackClock.resync()
        objectWillChange.send()
    }

    func updateVideoFit(for wallpaper: Wallpaper, fit: VideoFit) {
        guard let index = wallpapers.firstIndex(where: { $0.id == wallpaper.id }) else { return }
        wallpapers[index].videoFit = fit
        save()
        if activeWallpaperID == wallpaper.id { desktopManager.updateVideoFit(fit) }
    }

    func updateSpinePlacement(
        for wallpaper: Wallpaper,
        animation: String,
        scale: Double? = nil,
        offsetX: Double? = nil,
        offsetY: Double? = nil
    ) {
        guard let index = wallpapers.firstIndex(where: { $0.id == wallpaper.id }) else { return }
        if let scale { wallpapers[index].spineScale = scale }
        if let offsetX { wallpapers[index].spineOffsetX = offsetX }
        if let offsetY { wallpapers[index].spineOffsetY = offsetY }
        var placement = wallpapers[index].spinePlacement(for: animation)
        if let scale { placement.scale = scale }
        if let offsetX { placement.offsetX = offsetX }
        if let offsetY { placement.offsetY = offsetY }
        wallpapers[index].spinePlacementsByAnimation[animation] = placement
        save()
        if activeWallpaperID == wallpaper.id {
            desktopManager.updateSpinePlacement(
                SpinePlacement(
                    scale: placement.scale,
                    offsetX: placement.offsetX,
                    offsetY: placement.offsetY
                )
            )
        }
    }

    func updateSpineAnimation(for wallpaper: Wallpaper, animation: String) {
        guard let index = wallpapers.firstIndex(where: { $0.id == wallpaper.id }) else { return }
        wallpapers[index].spineAnimation = animation
        save()
        spinePreviewCache.removeValue(forKey: wallpaper.id)
        if activeWallpaperID == wallpaper.id { apply(wallpapers[index]) }
    }

    func setSpineInteractionEnabled(_ enabled: Bool) {
        guard spineInteractionEnabled != enabled else { return }
        spineInteractionEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "Stillwater.spineInteractionEnabled")
        desktopManager.setSpineInteractionEnabled(enabled)
    }

    func setSpineAntialiasingEnabled(_ enabled: Bool) {
        guard spineAntialiasingEnabled != enabled else { return }
        spineAntialiasingEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SpineRenderingSettings.antialiasingKey)
        refreshSpineRendering()
    }

    /// Returns the stored thumbnail for a Spine wallpaper, rendering one the first time.
    func spineThumbnail(for wallpaper: Wallpaper) async -> NSImage? {
        await thumbnailService.image(
            for: wallpaper,
            currentAnimation: { [weak self] in
                self?.wallpapers.first { $0.id == wallpaper.id }?.spineAnimation ?? wallpaper.spineAnimation
            },
            makePreview: { [weak self] in await self?.spinePreviewView(for: wallpaper) },
            discardPreview: { [weak self] in self?.spinePreviewCache.removeValue(forKey: wallpaper.id) }
        )
    }

    func resetSpineThumbnails() {
        SpineThumbnailStore.clear()
        thumbnailGeneration += 1
    }

    func setSpineFrameRate(_ rate: Int) {
        guard spineFrameRate != rate else { return }
        spineFrameRate = rate
        UserDefaults.standard.set(rate, forKey: SpineRenderingSettings.frameRateKey)
        refreshSpineRendering()
    }

    func setSpineUpscaleComputeUnits(_ units: SpineUpscaleComputeUnits) {
        guard spineUpscaleComputeUnits != units else { return }
        spineUpscaleComputeUnits = units
        UserDefaults.standard.set(units.rawValue, forKey: SpineRenderingSettings.computeUnitsKey)
        if case .model = spineUpscaleMode { refreshSpineRendering() }
    }

    func setSpineCoverageLimitEnabled(_ enabled: Bool) {
        guard spineCoverageLimitEnabled != enabled else { return }
        spineCoverageLimitEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SpineRenderingSettings.coverageLimitKey)
        desktopManager.updateCoverageSettings()
    }

    func setSpineCoverageThreshold(_ percent: Int) {
        let value = min(max(percent, 1), 100)
        guard spineCoverageThreshold != value else { return }
        spineCoverageThreshold = value
        UserDefaults.standard.set(value, forKey: SpineRenderingSettings.coverageThresholdKey)
        desktopManager.updateCoverageSettings()
    }

    func setSpineCoverageFrameRate(_ rate: Int) {
        let value = min(max(rate, 1), 60)
        guard spineCoverageFrameRate != value else { return }
        spineCoverageFrameRate = value
        UserDefaults.standard.set(value, forKey: SpineRenderingSettings.coverageFrameRateKey)
        desktopManager.updateCoverageSettings()
    }

    func setSpineUpscaleBatchSize(_ size: Int) {
        guard spineUpscaleBatchSize != size else { return }
        spineUpscaleBatchSize = size
        UserDefaults.standard.set(size, forKey: SpineRenderingSettings.batchSizeKey)
    }

    func setSpineUpscaleProgressive(_ enabled: Bool) {
        guard spineUpscaleProgressive != enabled else { return }
        spineUpscaleProgressive = enabled
        UserDefaults.standard.set(enabled, forKey: SpineRenderingSettings.progressiveKey)
    }

    func setSpineUpscaleMode(_ mode: SpineUpscaleMode) {
        guard spineUpscaleMode != mode else { return }
        spineUpscaleMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: SpineRenderingSettings.upscaleModeKey)
        refreshSpineRendering()
    }

    /// Rebuilds cached previews and the desktop wallpaper so new rendering options take effect.
    private func refreshSpineRendering() {
        spinePreviewCache.removeAll()
        objectWillChange.send()
        if let active = wallpapers.first(where: { $0.id == activeWallpaperID }) { apply(active) }
    }

    func setSpineDebugMode(_ enabled: Bool) {
        guard spineDebugMode != enabled else { return }
        spineDebugMode = enabled
        UserDefaults.standard.set(enabled, forKey: "Stillwater.spineDebugMode")
        desktopManager.setSpineDebugMode(enabled)
        spinePreviewCache.removeAll()
    }

    func interactionProfileDetails(for wallpaper: Wallpaper) -> (details: InteractionProfileDetails?, error: String?) {
        guard wallpaper.kind == .interactionSpine else { return (nil, nil) }
        do {
            let skeletonURL = try resolveBookmark(wallpaper.bookmark)
            let hasSkeletonAccess = skeletonURL.startAccessingSecurityScopedResource()
            defer {
                if hasSkeletonAccess { skeletonURL.stopAccessingSecurityScopedResource() }
            }
            let bookmarkedURL = wallpaper.interactionBookmark.flatMap { try? resolveBookmark($0) }
            guard let profileURL = bookmarkedURL ?? InteractionDiscovery.find(for: skeletonURL) else {
                return (nil, String(localized: "No interaction file was found nearby."))
            }
            let hasAccess = profileURL.startAccessingSecurityScopedResource()
            defer {
                if hasAccess { profileURL.stopAccessingSecurityScopedResource() }
            }
            let interaction = try StillwaterInteraction.load(from: profileURL)
            return (interaction.details(fileName: profileURL.lastPathComponent), nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    // swiftlint:disable:next function_body_length
    func spinePreviewView(for wallpaper: Wallpaper, forceDebug: Bool = false) async -> NSView? {
        if let cached = spinePreviewCache[wallpaper.id] { return cached }
        guard wallpaper.kind.isSpine,
              let atlasBookmark = wallpaper.atlasBookmark,
              let skeletonURL = try? resolveBookmark(wallpaper.bookmark),
              let atlasURL = try? resolveBookmark(atlasBookmark) else { return nil }
        let skeletonAccess = skeletonURL.startAccessingSecurityScopedResource()
        let atlasAccess = atlasURL.startAccessingSecurityScopedResource()
        defer {
            if skeletonAccess { skeletonURL.stopAccessingSecurityScopedResource() }
            if atlasAccess { atlasURL.stopAccessingSecurityScopedResource() }
        }
        do {
            let adapter = try SpineRuntimeRegistry.adapter(for: skeletonURL)
            let selectedAnimation = wallpaper.spineAnimation
            var matchesSelectedAnimation = true
            let interaction = wallpaper.kind == .interactionSpine
                ? try loadInteraction(bookmark: wallpaper.interactionBookmark)
                : nil
            let runtimeView = try await adapter.makeView(
                atlasURL: atlasURL,
                skeletonURL: skeletonURL,
                placement: SpinePlacement(),
                viewportSize: NSScreen.main?.frame.size ?? CGSize(width: 1280, height: 720),
                animation: selectedAnimation,
                showsPointerMarker: spineDebugMode || forceDebug || forcedDebugPreviewIDs.contains(wallpaper.id),
                debugOverlayEnabled: spineDebugMode || forceDebug || forcedDebugPreviewIDs.contains(wallpaper.id),
                interaction: interaction,
                backgroundAtlasURL: nil
            )
            if let index = wallpapers.firstIndex(where: { $0.id == wallpaper.id }) {
                wallpapers[index].spineAnimations = runtimeView.metadata.animations
                wallpapers[index].spineInteractionTargetBone = runtimeView.metadata.interactionTargetBone
                wallpapers[index].spineSupportsPointerInteraction = runtimeView.metadata.interactionTargetBone != nil
                let defaultAnimation = runtimeView.metadata.defaultAnimation
                    ?? runtimeView.metadata.animations.first?.name
                if wallpapers[index].spineAnimation.isEmpty, let defaultAnimation {
                    wallpapers[index].spineAnimation = defaultAnimation
                    matchesSelectedAnimation = selectedAnimation.isEmpty || selectedAnimation == defaultAnimation
                    if wallpapers[index].spinePlacementsByAnimation.isEmpty {
                        wallpapers[index].spinePlacementsByAnimation[defaultAnimation] = SpineAnimationPlacement(
                            scale: wallpapers[index].spineScale,
                            offsetX: wallpapers[index].spineOffsetX,
                            offsetY: wallpapers[index].spineOffsetY
                        )
                    }
                }
                if !temporaryCaptureWallpaperIDs.contains(wallpaper.id) { save() }
            }
            // A tile that scrolled away while the view was loading must not keep a live preview.
            if matchesSelectedAnimation {
                spinePreviewCache[wallpaper.id] = runtimeView.view
            }
            (runtimeView.view as? SpineDesktopPointerMarkerUpdating)?
                .updateDesktopPointerMarker(at: desktopManager.normalizedDesktopPointer)
            return runtimeView.view
        } catch {
            NSLog("Spine preview failed: %@", String(reflecting: error))
            return nil
        }
    }

    /// Where the desktop wallpaper currently is, when `wallpaper` is the one on the desktop.
    func desktopPlaybackTime(for wallpaper: Wallpaper) -> Double? {
        activeWallpaperID == wallpaper.id ? desktopManager.playbackPosition?.time : nil
    }

    /// Starts a hover preview of the on-desktop Spine wallpaper at the desktop's current animation time.
    func syncPreviewToDesktop(_ view: NSView, wallpaper: Wallpaper) {
        guard let time = desktopPlaybackTime(for: wallpaper),
              let host = view as? SpineInteractionHostView else { return }
        Task { @MainActor in
            for _ in 0 ..< 20 {
                if host.playback?.position() != nil {
                    host.playback?.seek(time)
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    /// Drops the cached preview of a thumbnail that left the screen so only visible tiles run a Spine view.
    func releaseSpinePreview(for wallpaper: Wallpaper) {
        spinePreviewCache.removeValue(forKey: wallpaper.id)
    }

    func remove(_ wallpaper: Wallpaper) {
        wallpapers.removeAll { $0.id == wallpaper.id }
        SpineThumbnailStore.remove(id: wallpaper.id)
        spinePreviewCache.removeValue(forKey: wallpaper.id)
        if activeWallpaperID == wallpaper.id {
            activeWallpaperID = nil
            desktopManager.closeAll()
            UserDefaults.standard.removeObject(forKey: Self.lastAppliedKey)
            if let first = wallpapers.first { apply(first) } else { syncLockScreen() }
        }
        save()
    }

    /// The files a wallpaper plays, for showing where they are.
    func sourceFiles(for wallpaper: Wallpaper) -> [WallpaperSourceFile] {
        func file(_ label: String, _ bookmark: Data?) -> WallpaperSourceFile? {
            guard let bookmark else { return nil }
            guard let url = try? resolveBookmark(bookmark) else {
                return WallpaperSourceFile(label: label, url: nil)
            }
            return WallpaperSourceFile(label: label, url: url)
        }
        if wallpaper.kind.isSpine {
            return [
                file(String(localized: "Skeleton"), wallpaper.bookmark),
                file(String(localized: "Atlas"), wallpaper.atlasBookmark),
                file(String(localized: "Interaction"), wallpaper.interactionBookmark)
            ].compactMap { $0 }
        }
        return [file(String(localized: "Video"), wallpaper.bookmark)].compactMap { $0 }
    }

    /// The audio types the active wallpaper's interaction file defines, for the sound settings.
    func audioTypesOfActiveWallpaper() -> [AudioTypeDefinition] {
        guard let wallpaper = wallpapers.first(where: { $0.id == activeWallpaperID }),
              wallpaper.kind == .interactionSpine,
              let interaction = try? loadInteraction(bookmark: wallpaper.interactionBookmark)
        else { return [] }
        return interaction.audioTypes
    }

    func resolvedURL(for wallpaper: Wallpaper) -> URL? {
        try? resolveBookmark(wallpaper.bookmark)
    }

    private func resolveBookmark(_ bookmark: Data) throws -> URL {
        if let path = String(data: bookmark, encoding: .utf8), path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        var stale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        } catch {
            // Support entries created by early builds that stored a path bookmark.
            url = try URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        }
        return url
    }

    /// Keeps one entry per Spine title or video file. Entries whose source file still exists win,
    /// then the oldest one, so earlier tuned settings survive.
    private func removingDuplicates(from items: [Wallpaper]) -> [Wallpaper] {
        func identity(of item: Wallpaper) -> (key: String, exists: Bool)? {
            guard let url = try? resolveBookmark(item.bookmark) else { return nil }
            let exists = FileManager.default.fileExists(atPath: url.path)
            let key = item.kind.isSpine
                ? "spine:\(item.title.lowercased())"
                : "video:\(url.standardizedFileURL.path)"
            return (key, exists)
        }
        var keptByKey: [String: (item: Wallpaper, exists: Bool)] = [:]
        for item in items {
            guard let identity = identity(of: item) else { continue }
            if let current = keptByKey[identity.key] {
                let candidateWins = (identity.exists && !current.exists)
                    || (identity.exists == current.exists && item.addedAt < current.item.addedAt)
                guard candidateWins else { continue }
            }
            keptByKey[identity.key] = (item, identity.exists)
        }
        let keptIDs = Set(keptByKey.values.map(\.item.id))
        return items.filter { item in
            identity(of: item) == nil || keptIDs.contains(item.id)
        }
    }

    private func isDuplicateSpine(sourceURL: URL) -> Bool {
        let sourcePath = sourceURL.standardizedFileURL.path
        return wallpapers.contains { wallpaper in
            guard wallpaper.kind.isSpine,
                  let existingURL = try? resolveBookmark(wallpaper.bookmark)
            else { return false }
            return existingURL.standardizedFileURL.path == sourcePath
        }
    }

    private func loadInteraction(bookmark: Data?) throws -> StillwaterInteraction? {
        guard let bookmark else { throw CocoaError(.fileReadCorruptFile) }
        let url = try resolveBookmark(bookmark)
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { url.stopAccessingSecurityScopedResource() }
        }
        return try StillwaterInteraction.load(from: url)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let saved = try JSONDecoder().decode([Wallpaper].self, from: data)
            wallpapers = removingDuplicates(from: saved)
            var didMigrate = wallpapers.count != saved.count
            for index in wallpapers.indices {
                let needsProfileLookup = wallpapers[index].kind == .spine
                    || (wallpapers[index].kind == .interactionSpine
                        && wallpapers[index].interactionBookmark == nil)
                guard needsProfileLookup,
                      let skeletonURL = try? resolveBookmark(wallpapers[index].bookmark)
                else { continue }
                if let bookmark = discoveredProfileBookmark(for: skeletonURL) {
                    wallpapers[index].kind = .interactionSpine
                    wallpapers[index].interactionBookmark = bookmark
                    didMigrate = true
                } else if wallpapers[index].kind == .interactionSpine {
                    wallpapers[index].kind = .spine
                    didMigrate = true
                }
            }
            if didMigrate { save() }
        } catch {
            errorMessage = "Could not load the wallpaper library: \(error.localizedDescription)"
        }
    }

    private func discoveredProfileBookmark(for skeletonURL: URL) -> Data? {
        guard let profileURL = InteractionDiscovery.find(for: skeletonURL) else { return nil }
        return try? Wallpaper.makeProfileBookmark(for: profileURL)
    }

    private func save() {
        do {
            let persisted = wallpapers.filter { !temporaryCaptureWallpaperIDs.contains($0.id) }
            let data = try JSONEncoder().encode(persisted)
            try data.write(to: storageURL, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
