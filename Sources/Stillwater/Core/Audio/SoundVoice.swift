import AVFoundation

/// What a player is made from: the file itself, or its decoded samples when `AVAudioPlayer` cannot play the format.
/// It opens Ogg Vorbis files but then refuses to play them, so those are decoded with `AVAudioFile` first.
private struct SoundSource {
    let url: URL
    private var wav: Data?

    init?(url: URL) {
        self.url = url
        if let player = try? AVAudioPlayer(contentsOf: url), player.prepareToPlay() { return }
        guard let wav = Self.decodedWAV(of: url) else { return nil }
        self.wav = wav
    }

    func makePlayer() -> AVAudioPlayer? {
        let player = wav.flatMap { try? AVAudioPlayer(data: $0) } ?? (try? AVAudioPlayer(contentsOf: url))
        player?.prepareToPlay()
        return player
    }

    /// 16 bit PCM in a WAV container.
    private static func decodedWAV(of url: URL) -> Data? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(
                  pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
              ),
              (try? file.read(into: buffer)) != nil, let channels = buffer.floatChannelData
        else { return nil }
        let channelCount = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        var samples = [Int16](repeating: 0, count: frames * channelCount)
        for frame in 0 ..< frames {
            for channel in 0 ..< channelCount {
                samples[frame * channelCount + channel] = Int16(max(-1, min(1, channels[channel][frame])) * 32767)
            }
        }
        let rate = UInt32(buffer.format.sampleRate)
        let dataSize = UInt32(samples.count * 2)
        var header = Data()
        func append(_ value: some FixedWidthInteger) {
            withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: Array("RIFF".utf8)); append(36 + dataSize)
        header.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1))
        append(UInt16(channelCount)); append(rate); append(rate * UInt32(channelCount) * 2)
        append(UInt16(channelCount * 2)); append(UInt16(16))
        header.append(contentsOf: Array("data".utf8)); append(dataSize)
        return header + samples.withUnsafeBytes { Data($0) }
    }
}

/// One playing sound. A repeating sound with a cross-fade uses two players that overlap at the seam.
@MainActor
final class SoundVoice {
    private var players: [AVAudioPlayer]
    private var current = 0
    private var isFading = false
    private var timer: Timer?
    private var pausedPlayers: [AVAudioPlayer] = []
    private let loop: SoundLoop?
    private var volume: Float

    /// `nil` when the file cannot be decoded.
    init?(url: URL, loop: SoundLoop?, volume: Float) {
        guard let source = SoundSource(url: url), let first = source.makePlayer() else { return nil }
        self.loop = loop
        self.volume = volume
        players = [first]
        first.volume = volume
        if let loop {
            first.currentTime = min(loop.offset, max(0, first.duration - 0.01))
            if loop.transition > 0, let second = source.makePlayer() {
                players.append(second)
            } else if loop.start == 0, loop.end == 0 {
                first.numberOfLoops = -1
            }
        }
    }

    var isPlaying: Bool { players.contains { $0.isPlaying } }

    func play() {
        players[current].play()
        guard let loop, players.count > 1 || players[0].numberOfLoops == 0 else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(loop) }
        }
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        // Only what is playing now is resumed later; a sound that has already ended must stay ended.
        pausedPlayers = players.filter(\.isPlaying)
        players.forEach { $0.pause() }
    }

    func resume() {
        pausedPlayers.forEach { $0.play() }
        pausedPlayers = []
        if let loop, timer == nil, isPlaying, players.count > 1 || players[0].numberOfLoops == 0 {
            timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(loop) }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        players.forEach { $0.stop() }
    }

    func setVolume(_ newValue: Float) {
        volume = newValue
        if !isFading { players[current].volume = newValue }
    }

    private func tick(_ loop: SoundLoop) {
        let player = players[current]
        let end = loop.end > 0 ? min(loop.end, player.duration) : player.duration
        let start = min(loop.start, max(0, end - 0.05))
        let transition = min(loop.transition, (end - start) / 2)
        if players.count > 1, transition > 0 {
            let other = players[1 - current]
            let begin = end - transition
            if player.currentTime >= begin {
                if !isFading {
                    isFading = true
                    other.currentTime = start
                    other.volume = 0
                    other.play()
                }
                let fraction = Float(min(1, (player.currentTime - begin) / transition))
                player.volume = volume * (1 - fraction)
                other.volume = volume * fraction
                if player.currentTime >= end - 0.001 || !player.isPlaying { finishFade(from: player, to: other) }
            } else if !player.isPlaying, isFading {
                finishFade(from: player, to: other)
            }
        } else if player.currentTime >= end - 0.01 || !player.isPlaying {
            player.currentTime = start
            if !player.isPlaying { player.play() }
        }
    }

    private func finishFade(from old: AVAudioPlayer, to new: AVAudioPlayer) {
        old.stop()
        new.volume = volume
        current = 1 - current
        isFading = false
    }
}
