/// Moments within one frame at which a controller calls registered handlers. Listed in the order they occur.
public enum SpineFramePhase: CaseIterable, Sendable {
    /// Before the very first frame moves time forward, and never again. Playback that begins here keeps
    /// whatever pose was set up earlier for framing until the view is on screen.
    case prepare
    /// Animations and the physics clock have moved forward; bones are in their local pose and world
    /// transforms are still stale. A local position written here is visible in this frame.
    case posed
    /// World transforms and constraints are done, so positions are final for hit tests and overlays.
    /// A local position written here becomes visible one frame later.
    case settled
    /// The frame has been handed to the display.
    case presented
}

/// Handlers registered per phase, run in registration order.
public struct SpineFrameHandlers<Owner: AnyObject> {
    public typealias Handler = (Owner) -> Void

    private var handlers: [SpineFramePhase: [Handler]] = [:]

    public init() {}

    public mutating func add(_ phase: SpineFramePhase, _ handler: @escaping Handler) {
        handlers[phase, default: []].append(handler)
    }

    public func run(_ phase: SpineFramePhase, for owner: Owner) {
        handlers[phase]?.forEach { $0(owner) }
    }
}
