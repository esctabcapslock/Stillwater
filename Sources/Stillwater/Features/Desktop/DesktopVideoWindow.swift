import AppKit
import AVFoundation

@MainActor
final class DesktopWallpaperWindow: NSWindow {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerView = PlayerLayerView()
    private var subtitlesEnabled = false
    /// What the wallpaper itself asks for; the all-sounds switch can still silence it.
    private var wantsAudio = false
    private var soundObserver: NSObjectProtocol?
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
        playerView.frame = contentView?.bounds ?? .zero
        playerView.autoresizingMask = [.width, .height]
        contentView = playerView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Current position and length of the playing item in seconds, once the length is known.
    var playbackPosition: PlaybackPosition? {
        guard let item = player.currentItem else { return nil }
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return nil }
        let elapsed = min(max(0, player.currentTime().seconds), duration)
        return PlaybackPosition(time: elapsed, duration: duration, loops: true)
    }

    func setPaused(_ paused: Bool) {
        if paused { player.pause() } else { player.play() }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
    }

    private func setWantsAudio(_ wanted: Bool) {
        wantsAudio = wanted
        applyMute()
        observeSoundSettings()
    }

    private func observeSoundSettings() {
        guard soundObserver == nil else { return }
        soundObserver = NotificationCenter.default.addObserver(
            forName: SoundSettings.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyMute() }
        }
    }

    private func applyMute() {
        player.isMuted = !(wantsAudio && SoundSettings.allSoundsEnabled)
    }

    func setFit(_ fit: VideoFit) {
        playerView.fit = fit
    }

    func play(url: URL, audioEnabled: Bool, subtitlesEnabled: Bool, fit: VideoFit = .fill) {
        playerView.fit = fit
        playerView.videoSize = .zero
        self.subtitlesEnabled = subtitlesEnabled
        setWantsAudio(audioEnabled)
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
        Task { [weak self] in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let natural = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform)
            else { return }
            let size = natural.applying(transform)
            self?.playerView.videoSize = CGSize(width: abs(size.width), height: abs(size.height))
        }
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
    var fit = VideoFit.fill { didSet { needsLayout = true } }
    var videoSize = CGSize.zero { didSet { needsLayout = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(playerLayer)
    }

    required init?(coder _: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        switch fit {
        case .fill: place(.resizeAspectFill, in: bounds)
        case .fit: place(.resizeAspect, in: bounds)
        case .stretch: place(.resize, in: bounds)
        case .fitWidth, .fitHeight:
            guard videoSize.width > 0, videoSize.height > 0 else {
                place(.resizeAspect, in: bounds)
                return
            }
            let aspect = videoSize.width / videoSize.height
            let size = fit == .fitWidth
                ? CGSize(width: bounds.width, height: bounds.width / aspect)
                : CGSize(width: bounds.height * aspect, height: bounds.height)
            place(.resize, in: CGRect(
                x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                width: size.width, height: size.height
            ))
        }
    }

    private func place(_ gravity: AVLayerVideoGravity, in frame: CGRect) {
        playerLayer.videoGravity = gravity
        playerLayer.frame = frame
    }
}
