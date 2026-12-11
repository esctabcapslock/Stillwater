import AppKit
import Combine
import SwiftUI

/// Shows how far the desktop wallpaper has played and lets the user drag to another point.
struct PlaybackBar: View {
    let clock: PlaybackClock
    let seek: (Double) -> Void
    let setPaused: (Bool) -> Void
    /// How many copies of the bar are on screen. A layout change can run one copy's disappearance after another's
    /// appearance, so a count stays right where a yes/no flag would end up wrong.
    @State private var onScreenCount = 0
    @State private var windowVisible = false

    var body: some View {
        PlaybackControls(clock: clock, seek: seek, setPaused: setPaused)
            .frame(height: 22)
            .background(WindowVisibilityReader { windowVisible = $0 })
            .onAppear { onScreenCount += 1 }
            .onDisappear { onScreenCount -= 1 }
            .onChange(of: onScreenCount > 0 && windowVisible) { clock.setActive($0) }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

/// Hosts the AppKit controls. It subscribes to the clock and only touches the views whose values changed.
private struct PlaybackControls: NSViewRepresentable {
    let clock: PlaybackClock
    let seek: (Double) -> Void
    let setPaused: (Bool) -> Void

    func makeNSView(context _: Context) -> PlaybackControlsView {
        PlaybackControlsView(clock: clock, seek: seek, setPaused: setPaused)
    }

    func updateNSView(_ view: PlaybackControlsView, context _: Context) {
        view.seek = seek
        view.setPaused = setPaused
    }
}

/// The pause button, the elapsed time, the track and the duration, as one row of AppKit views.
@MainActor
private final class PlaybackControlsView: NSView {
    var seek: (Double) -> Void
    var setPaused: (Bool) -> Void
    private let clock: PlaybackClock
    private let button = NSButton()
    private let elapsedLabel = NSTextField(labelWithString: "")
    private let durationLabel = NSTextField(labelWithString: "")
    private let track = ScrubTrackView()
    private var duration = 0.0
    private var shownPaused: Bool?
    private var cancellable: AnyCancellable?

    init(clock: PlaybackClock, seek: @escaping (Double) -> Void, setPaused: @escaping (Bool) -> Void) {
        self.clock = clock
        self.seek = seek
        self.setPaused = setPaused
        super.init(frame: .zero)
        build()
        cancellable = clock.$state.sink { [weak self] state in
            MainActor.assumeIsolated { self?.apply(state) }
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    private func build() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        for label in [elapsedLabel, durationLabel] {
            label.font = font
            label.textColor = .secondaryLabelColor
            label.setContentHuggingPriority(.required, for: .horizontal)
        }
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.target = self
        button.action = #selector(togglePause)
        button.setContentHuggingPriority(.required, for: .horizontal)
        track.setContentHuggingPriority(.defaultLow, for: .horizontal)
        track.onScrub = { [weak self] fraction in
            guard let self else { return }
            let seconds = fraction * duration
            elapsedLabel.stringValue = PlaybackBar.format(seconds)
            seek(seconds)
        }
        let row = NSStackView(views: [button, elapsedLabel, track, durationLabel])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        apply(nil)
    }

    private func apply(_ state: PlaybackClock.State?) {
        guard let state else {
            setControlsEnabled(false)
            return
        }
        setControlsEnabled(true)
        duration = state.duration
        if shownPaused != state.isPaused {
            shownPaused = state.isPaused
            button.image = NSImage(
                systemSymbolName: state.isPaused ? "play.fill" : "pause.fill", accessibilityDescription: nil
            )
            button.toolTip = state.isPaused ? "Resume" : "Pause"
        }
        // The text changes once a second at most, so it is only rewritten when it changed.
        let time = PlaybackBar.format(state.time)
        if elapsedLabel.stringValue != time { elapsedLabel.stringValue = time }
        let length = PlaybackBar.format(state.duration)
        if durationLabel.stringValue != length { durationLabel.stringValue = length }
        // While a drag is running the track follows the pointer; otherwise it glides to the new position.
        guard !track.isDragging else { return }
        track.show(
            fraction: state.duration > 0 ? state.time / state.duration : 0,
            duration: state.duration,
            loops: state.loops,
            playing: !state.isPaused
        )
    }

    private func setControlsEnabled(_ enabled: Bool) {
        button.isEnabled = enabled
        track.isInteractive = enabled
        if !enabled {
            elapsedLabel.stringValue = PlaybackBar.format(0)
            durationLabel.stringValue = PlaybackBar.format(0)
            track.reset()
        }
    }

    @objc private func togglePause() {
        setPaused(!(clock.state?.isPaused ?? false))
    }
}

/// The settings the animations of the track were built for.
private struct BuiltAnimation {
    var duration: Double
    var loops: Bool
    var width: CGFloat
}

/// A progress track drawn with Core Animation. The fill and the knob each run one animation that lasts the length of
/// the playing animation and repeats when it loops. Its place is set by moving the layer's time offset, so position
/// updates never add or restart an animation, and the motion is run by the render server.
@MainActor
private final class ScrubTrackView: NSView {
    /// Called with the chosen position, from 0 to 1, while the person drags.
    var onScrub: ((Double) -> Void)?
    var isInteractive = true
    private(set) var isDragging = false
    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let knobLayer = CALayer()
    private var duration = 0.0
    private var loops = false
    private var isPlaying = false
    /// The fraction the bar should show, from 0 to 1.
    private var position = 0.0
    /// The size and settings the animations were built for; nil when there are none.
    private var built: BuiltAnimation?
    /// When the animations started, on the fill layer's own timeline.
    private var animationStart: CFTimeInterval = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        trackLayer.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        trackLayer.cornerRadius = 2
        fillLayer.backgroundColor = NSColor.secondaryLabelColor.cgColor
        fillLayer.cornerRadius = 2
        fillLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        knobLayer.backgroundColor = NSColor.white.cgColor
        knobLayer.cornerRadius = 5
        knobLayer.shadowOpacity = 0.25
        knobLayer.shadowRadius = 1
        knobLayer.shadowOffset = CGSize(width: 0, height: -0.5)
        for layer in [trackLayer, fillLayer, knobLayer] {
            self.layer?.addSublayer(layer)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 12)
    }

    override func layout() {
        super.layout()
        placeLayers()
        if let built, built.width != bounds.width {
            buildAnimations()
            align()
        }
    }

    /// Lays out the static layers for the current size, without animation.
    private func placeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let trackHeight: CGFloat = 4
        trackLayer.frame = CGRect(x: 0, y: bounds.midY - trackHeight / 2, width: bounds.width, height: trackHeight)
        fillLayer.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: trackHeight)
        fillLayer.position = CGPoint(x: 0, y: bounds.midY)
        knobLayer.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        knobLayer.position = CGPoint(x: 0, y: bounds.midY)
        CATransaction.commit()
    }

    /// Shows `fraction` of an animation that lasts `duration` seconds. Playing moves the bar on by itself.
    func show(fraction: Double, duration newDuration: Double, loops newLoops: Bool, playing: Bool) {
        position = min(max(fraction, 0), 1)
        duration = newDuration
        loops = newLoops
        if playing != isPlaying { setPlaying(playing) }
        if built?.duration != duration || built?.loops != loops || built?.width != bounds.width {
            buildAnimations()
        }
        align()
    }

    /// Removes the animations and empties the track, for when nothing is playing.
    func reset() {
        duration = 0
        position = 0
        built = nil
        fillLayer.removeAllAnimations()
        knobLayer.removeAllAnimations()
        align()
    }

    /// One animation per layer, covering the whole length of the playing animation.
    private func buildAnimations() {
        fillLayer.removeAllAnimations()
        knobLayer.removeAllAnimations()
        built = BuiltAnimation(duration: duration, loops: loops, width: bounds.width)
        guard duration > 0 else { return }
        let count: Float = loops ? .infinity : 1
        fillLayer.add(makeAnimation("transform.scale.x", from: 0, to: 1, count: count), forKey: "fill")
        knobLayer.add(makeAnimation("position.x", from: 0, to: bounds.width, count: count), forKey: "knob")
        animationStart = fillLayer.convertTime(CACurrentMediaTime(), from: nil)
    }

    private func makeAnimation(_ path: String, from: CGFloat, to: CGFloat, count: Float) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = NSNumber(value: Double(from))
        animation.toValue = NSNumber(value: Double(to))
        animation.duration = duration
        animation.repeatCount = count
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        return animation
    }

    /// Moves the animations to `position` by changing the layers' time offset. Nothing is added or restarted.
    private func align() {
        guard duration > 0, built != nil else { return }
        let target = position * duration
        let now = fillLayer.convertTime(CACurrentMediaTime(), from: nil)
        let phase = now - animationStart
        var change: Double = if loops {
            Self.wrapped(target - phase.truncatingRemainder(dividingBy: duration), by: duration)
        } else {
            target - phase
        }
        for layer in [fillLayer, knobLayer] {
            layer.timeOffset += change
        }
    }

    private static func wrapped(_ difference: Double, by length: Double) -> Double {
        var result = difference.truncatingRemainder(dividingBy: length)
        if result > length / 2 { result -= length } else if result < -length / 2 { result += length }
        return result
    }

    /// Starts or stops the motion. The layers keep their place when they stop and continue from it.
    private func setPlaying(_ playing: Bool) {
        isPlaying = playing
        for layer in [fillLayer, knobLayer] {
            if playing { resume(layer) } else { pause(layer) }
        }
    }

    private func pause(_ layer: CALayer) {
        let frozen = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.speed = 0
        layer.timeOffset = frozen
    }

    private func resume(_ layer: CALayer) {
        let frozen = layer.timeOffset
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - frozen
    }

    private func fractionAt(_ event: NSEvent) -> Double {
        let pointX = convert(event.locationInWindow, from: nil).x
        return Double(min(max(pointX / max(bounds.width, 1), 0), 1))
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive else { return }
        isDragging = true
        scrub(to: fractionAt(event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        scrub(to: fractionAt(event))
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        scrub(to: fractionAt(event))
        isDragging = false
    }

    /// The person chose a point: the bar goes there at once.
    private func scrub(to value: Double) {
        position = value
        align()
        onScrub?(value)
    }
}

/// Reports whether the window that hosts the view is visible on screen (not hidden, minimized or covered).
private struct WindowVisibilityReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context _: Context) -> Watcher { Watcher(onChange: onChange) }

    func updateNSView(_ view: Watcher, context _: Context) {
        view.onChange = onChange
    }

    final class Watcher: NSView {
        var onChange: (Bool) -> Void
        /// Only touched on the main thread and in deinit, when nothing else can reach the view.
        private nonisolated(unsafe) var token: NSObjectProtocol?

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { fatalError() }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else {
                onChange(false)
                return
            }
            onChange(window.occlusionState.contains(.visible))
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] note in
                guard let changed = note.object as? NSWindow else { return }
                MainActor.assumeIsolated { self?.onChange(changed.occlusionState.contains(.visible)) }
            }
        }
    }
}
