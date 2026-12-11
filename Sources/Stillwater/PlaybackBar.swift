import SwiftUI

/// Shows how far the desktop wallpaper has played and lets the user drag to another point.
struct PlaybackBar: View {
    let position: () -> (time: Double, duration: Double)?
    let seek: (Double) -> Void
    let isPaused: () -> Bool
    let setPaused: (Bool) -> Void
    @State private var isDragging = false
    @State private var dragTime = 0.0
    @State private var isHovering = false

    var body: some View {
        // Each tick re-lays out the whole library window, so tick fast only while the bar is being used.
        TimelineView(.periodic(from: .now, by: isHovering || isDragging ? 0.25 : 1)) { _ in
            if let current = position() {
                HStack(spacing: 8) {
                    Button {
                        setPaused(!isPaused())
                    } label: {
                        Image(systemName: isPaused() ? "play.fill" : "pause.fill")
                            .frame(width: 14)
                    }
                    .buttonStyle(.borderless)
                    .help(isPaused() ? "Resume" : "Pause")
                    Text(Self.format(isDragging ? dragTime : current.time))
                        .fixedSize()
                    Slider(
                        value: Binding(
                            get: { isDragging ? dragTime : min(current.time, current.duration) },
                            set: { value in
                                dragTime = value
                                isDragging = true
                                seek(value)
                            }
                        ),
                        in: 0 ... current.duration
                    ) { editing in
                        if !editing { isDragging = false }
                    }
                    .controlSize(.small)
                    // A new source has a new length; rebuild the slider so its range and thumb follow.
                    .id(Int((current.duration * 100).rounded()))
                    Text(Self.format(current.duration))
                        .fixedSize()
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .onHover { isHovering = $0 }
            }
        }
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
