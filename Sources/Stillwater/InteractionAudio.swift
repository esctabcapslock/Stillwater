import AVFoundation

/// Plays the sounds of the desktop wallpaper. One instance serves every display, so a looping music file started
/// by several views plays once. Previews and thumbnails never get one and stay silent.
@MainActor
final class InteractionAudio {
    private struct Entry {
        let voice: SoundVoice
        let sound: SoundAction
        let type: AudioTypeDefinition?
        let path: String
    }

    private struct Request {
        let sound: SoundAction
        let url: URL
        let type: AudioTypeDefinition?
    }

    /// A sound waiting for its delay.
    private struct Pending {
        let id = UUID()
        let request: Request
        var remaining: TimeInterval
        var firesAt: Date?
    }

    private var entries: [Entry] = []
    private var pendings: [UUID: Pending] = [:]
    /// Looping sounds that were asked for, started again when their audio type is switched back on.
    private var wantedLoops: [String: Request] = [:]
    private var isPaused = false
    /// Bumped by `stopAll` so sounds still waiting for their delay do not start afterwards.
    private var generation = 0
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: SoundSettings.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Plays `sound`; `baseURL` is the folder of the interaction file it is relative to and `type` is the
    /// definition of its audio type, nil for a sound without one.
    func play(_ sound: SoundAction, baseURL: URL?, type: AudioTypeDefinition?) {
        guard let baseURL else { return }
        let url = baseURL.appendingPathComponent(sound.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let request = Request(sound: sound, url: url, type: type)
        if sound.loop != nil { wantedLoops[url.standardizedFileURL.path] = request }
        guard sound.delay > 0 else {
            start(request)
            return
        }
        schedule(Pending(request: request, remaining: sound.delay))
    }

    /// Starts a sound after its delay. While paused the delay does not run, so a voice stays in step with the
    /// animation it belongs to.
    private func schedule(_ pending: Pending) {
        var pending = pending
        pending.firesAt = isPaused ? nil : Date().addingTimeInterval(pending.remaining)
        let id = pending.id
        if !isPaused {
            let current = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + pending.remaining) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == current, let item = self.pendings.removeValue(forKey: id),
                          item.firesAt != nil else { return }
                    self.start(item.request)
                }
            }
        }
        pendings[id] = pending
    }

    private func isEnabled(_ type: AudioTypeDefinition?) -> Bool {
        SoundSettings.allSoundsEnabled && (type.map(SoundSettings.isEnabled) ?? true)
    }

    private func start(_ request: Request) {
        guard !isPaused else { return }
        entries.removeAll { !$0.voice.isPlaying && !isPaused }
        guard isEnabled(request.type) else { return }
        let path = request.url.standardizedFileURL.path
        let running = entries.first { $0.path == path && $0.sound.loop != nil }
        if request.sound.loop != nil, let running {
            running.voice.setVolume(volume(for: request.sound, type: request.type))
            return
        }
        guard let voice = SoundVoice(
            url: request.url, loop: request.sound.loop, volume: volume(for: request.sound, type: request.type)
        ) else {
            NSLog("Sound could not be played: %@", request.url.lastPathComponent)
            return
        }
        entries.append(Entry(voice: voice, sound: request.sound, type: request.type, path: path))
        if !isPaused { voice.play() }
    }

    private func volume(for sound: SoundAction, type: AudioTypeDefinition?) -> Float {
        Float(sound.volume * (type.map(SoundSettings.volume) ?? 1))
    }

    func setPaused(_ paused: Bool) {
        guard paused != isPaused else { return }
        isPaused = paused
        for entry in entries {
            if paused { entry.voice.pause() } else { entry.voice.resume() }
        }
        let waiting = Array(pendings.values)
        generation += 1
        pendings.removeAll()
        for var item in waiting {
            if paused, let firesAt = item.firesAt { item.remaining = max(0, firesAt.timeIntervalSinceNow) }
            schedule(item)
        }
        // A loop switched off and on again while paused could not start then; it starts now.
        if !paused { startWantedLoops() }
    }

    private func startWantedLoops() {
        for request in wantedLoops.values where isEnabled(request.type) { start(request) }
    }

    /// Stops everything, including sounds that are still waiting to start.
    func stopAll() {
        generation += 1
        pendings.removeAll()
        entries.forEach { $0.voice.stop() }
        entries.removeAll()
        wantedLoops.removeAll()
    }

    private func settingsChanged() {
        for entry in entries {
            if isEnabled(entry.type) {
                entry.voice.setVolume(volume(for: entry.sound, type: entry.type))
            } else {
                entry.voice.stop()
            }
        }
        entries.removeAll { !$0.voice.isPlaying && !isPaused }
        startWantedLoops()
    }
}
