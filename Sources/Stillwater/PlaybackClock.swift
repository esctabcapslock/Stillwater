import Combine
import Foundation

/// A position read from the engine: the time in seconds, the length of the animation, and whether it loops.
struct PlaybackPosition: Equatable {
    var time: Double
    var duration: Double
    var loops: Bool
}

/// The desktop's playback position. The engine is read at a few moments: when the bar appears, on pause, resume and
/// seek, when the wallpaper changes, and as a check. Between reads the position is calculated from the last reading
/// and the speed the animation has really been running at, measured from the readings. A check takes the engine's
/// value at once. While the bar is new, checks come every second, so the speed settles quickly; after that they come
/// every 5 seconds. Large differences during the first seconds are ignored, because the desktop may still be swapping
/// its windows.
@MainActor
final class PlaybackClock: ObservableObject {
    struct State: Equatable {
        var time: Double
        var duration: Double
        var isPaused: Bool
        var loops: Bool
    }

    /// A reading turned into a starting point for calculating the position.
    private struct Anchor {
        var time: Double
        var duration: Double
        var loops: Bool
        var isPaused: Bool
        var at: Date
        /// Seconds of animation per second of real time, as measured.
        var rate: Double
    }

    @Published private(set) var state: State?
    private let read: () -> PlaybackPosition?
    private let paused: () -> Bool
    private var anchor: Anchor?
    private var lastReading: (position: PlaybackPosition, at: Date)?
    private var shownSince: Date?
    private var displayTimer: Timer?
    private var checkTimer: Timer?

    /// Seconds between two publications.
    static let publishInterval: TimeInterval = 1
    /// Seconds between two engine reads once the speed has settled.
    private static let checkInterval: TimeInterval = 5
    /// Seconds between two engine reads while the bar is new.
    private static let warmupCheckInterval: TimeInterval = 1
    private static let warmupDuration: TimeInterval = 15
    /// While the bar is new, a difference larger than this (seconds) is ignored.
    private static let warmupIgnoreLimit: Double = 2
    /// The speed is kept between 0 and this, so one bad reading cannot send the bar far ahead or backward.
    private static let maxRate: Double = 1.5

    init(read: @escaping () -> PlaybackPosition?, paused: @escaping () -> Bool) {
        self.read = read
        self.paused = paused
    }

    /// Starts or stops the publications. Starting reads the engine once, so the bar never shows an old value.
    func setActive(_ active: Bool) {
        guard active else {
            displayTimer?.invalidate()
            displayTimer = nil
            checkTimer?.invalidate()
            checkTimer = nil
            shownSince = nil
            return
        }
        guard displayTimer == nil else { return }
        shownSince = Date()
        snap()
        displayTimer = scheduled(every: Self.publishInterval) { [weak self] in self?.publish() }
        scheduleCheck()
    }

    /// Reads the engine and takes the reading as the position at once. Used when the person acts.
    func resync() {
        snap()
    }

    /// Moves the position to a value the person chose, without asking the engine.
    func jump(to seconds: Double) {
        guard let current = anchor else { return }
        lastReading = nil
        anchor = Anchor(
            time: seconds, duration: current.duration, loops: current.loops, isPaused: current.isPaused,
            at: Date(), rate: current.rate
        )
        publish()
    }

    private var isWarming: Bool {
        guard let shownSince else { return false }
        return Date().timeIntervalSince(shownSince) < Self.warmupDuration
    }

    private func scheduleCheck() {
        checkTimer?.invalidate()
        let interval = isWarming ? Self.warmupCheckInterval : Self.checkInterval
        checkTimer = scheduled(every: interval) { [weak self] in
            self?.check()
            self?.scheduleCheck()
        }
    }

    private func snap() {
        if let reading = read() {
            lastReading = nil
            adopt(reading, rate: anchor?.rate ?? 1)
        } else {
            anchor = nil
            publish()
        }
    }

    /// Takes a reading as the new position at once.
    private func adopt(_ reading: PlaybackPosition, rate: Double) {
        anchor = Anchor(
            time: reading.time, duration: reading.duration, loops: reading.loops,
            isPaused: paused(), at: Date(), rate: rate
        )
        publish()
    }

    /// Reads the engine, measures how fast the animation has been running since the last reading, and takes the
    /// reading as the position at once.
    private func check() {
        let now = Date()
        guard let reading = read() else {
            anchor = nil
            lastReading = nil
            publish()
            return
        }
        let previous = lastReading
        lastReading = (reading, now)
        guard let current = anchor else {
            adopt(reading, rate: 1)
            return
        }
        let calculated = position(of: current, at: now)
        var difference = reading.time - calculated
        if reading.loops, reading.duration > 0 {
            difference = Self.wrapped(difference, by: reading.duration)
        }
        if isWarming, abs(difference) > Self.warmupIgnoreLimit { return }
        var rate = current.rate
        if let previous, !paused(), now.timeIntervalSince(previous.at) > 0.5 {
            var moved = reading.time - previous.position.time
            if reading.loops, reading.duration > 0 {
                moved = Self.wrapped(moved, by: reading.duration)
            }
            rate = min(max(moved / now.timeIntervalSince(previous.at), 0), Self.maxRate)
        }
        adopt(reading, rate: rate)
    }

    /// The position at `now`, from the anchor and the measured speed.
    private func position(of anchor: Anchor, at now: Date) -> Double {
        guard !anchor.isPaused else { return anchor.time }
        let raw = anchor.time + now.timeIntervalSince(anchor.at) * anchor.rate
        guard anchor.duration > 0 else { return raw }
        // A looping animation wraps around; any other one stops at its end.
        return anchor.loops ? raw.truncatingRemainder(dividingBy: anchor.duration) : min(raw, anchor.duration)
    }

    private func publish() {
        guard let anchor else {
            if state != nil { state = nil }
            return
        }
        let next = State(
            time: position(of: anchor, at: Date()), duration: anchor.duration,
            isPaused: anchor.isPaused, loops: anchor.loops
        )
        if next != state { state = next }
    }

    /// Moves a difference into the range -half to +half of a loop, so a wrap-around is not seen as a jump.
    private static func wrapped(_ difference: Double, by length: Double) -> Double {
        var result = difference.truncatingRemainder(dividingBy: length)
        if result > length / 2 { result -= length } else if result < -length / 2 { result += length }
        return result
    }

    private func scheduled(every interval: TimeInterval, _ work: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { work() }
        }
        timer.tolerance = interval / 10
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
