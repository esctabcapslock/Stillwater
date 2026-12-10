import AppKit
import AVFoundation

@MainActor
final class DesktopWallpaperWindow: NSWindow {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerView = PlayerLayerView()
    private var subtitlesEnabled = false
    var onPlaybackError: ((Error) -> Void)?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        playerView.playerLayer.player = player
        playerView.playerLayer.videoGravity = .resizeAspectFill
        playerView.frame = contentView?.bounds ?? .zero
        playerView.autoresizingMask = [.width, .height]
        contentView = playerView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func play(url: URL, audioEnabled: Bool, subtitlesEnabled: Bool) {
        self.subtitlesEnabled = subtitlesEnabled
        player.isMuted = !audioEnabled
        let item = AVPlayerItem(url: url)
        Task { [weak self, weak item] in
            guard let self, let item else { return }
            do {
                guard self.subtitlesEnabled,
                      let groups = try await item.asset.loadMediaSelectionGroup(for: .legible)
                else { return }
                item.select(groups.options.first, in: groups)
            } catch {
                NSLog("Failed to load subtitle tracks: %@", error.localizedDescription)
            }
        }
        looper = AVPlayerLooper(player: player, templateItem: item)
        let statusObserver = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            guard observedItem.status == .failed, let error = observedItem.error else { return }
            Task { @MainActor in self?.onPlaybackError?(error) }
        }
        playbackStatusObserver = statusObserver
        player.play()
        let itemToCheck = item
        Task { [weak self, weak itemToCheck] in
            guard let self, let itemToCheck else { return }
            do {
                let playable = try await itemToCheck.asset.load(.isPlayable)
                guard playable else {
                    onPlaybackError?(NSError(
                        domain: "Stillwater.Playback",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "The selected file is not a playable video."]
                    ))
                    return
                }
                _ = try await itemToCheck.asset.load(.tracks)
            } catch {
                onPlaybackError?(error)
            }
        }
    }

    private var playbackStatusObserver: NSKeyValueObservation?
}

@MainActor
private final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = playerLayer
    }

    required init?(coder _: NSCoder) { nil }
}
