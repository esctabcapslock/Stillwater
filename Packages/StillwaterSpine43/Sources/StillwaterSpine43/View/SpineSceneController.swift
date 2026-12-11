import CoreGraphics
import Foundation
import StillwaterSpineMetal

/// Steps one instance for a view, one frame at a time, and converts points between the view and the skeleton.
///
/// A frame goes through ``SpineFramePhase/prepare`` (on the first frame alone), moving animations and physics
/// forward, ``SpineFramePhase/posed``, computing world transforms, ``SpineFramePhase/settled``, drawing, and
/// finally ``SpineFramePhase/presented``.
@MainActor
public final class SpineSceneController: SpineFrameDriver {
    public let instance: SpineInstance
    public var visibleRegion: CGRect
    public private(set) var viewSize = CGSize.zero
    public private(set) var hasStarted = false
    private var handlers = SpineFrameHandlers<SpineSceneController>()

    public init(instance: SpineInstance, visibleRegion: CGRect) {
        self.instance = instance
        self.visibleRegion = visibleRegion
    }

    /// Calls `handler` whenever a frame reaches `phase`; ``SpineFramePhase/prepare`` is reached once.
    /// Handlers of the same phase are called in the order they were added.
    public func on(_ phase: SpineFramePhase, perform handler: @escaping (SpineSceneController) -> Void) {
        handlers.add(phase, handler)
    }

    public var skeleton: SpineSkeleton { instance.skeleton }
    public var playback: SpinePlayback { instance.playback }
    public var animations: [SpineAnimation] { instance.animations }

    public func animation(named name: String) -> SpineAnimation? {
        instance.asset.animation(named: name)
    }

    public var frameSource: SpineFrameSource { instance }
    public var blendSpace: SpineBlendSpace { instance.asset.blendSpace }

    public func prepareFrame(delta: Float, viewSize: CGSize) {
        self.viewSize = viewSize
        if !hasStarted {
            hasStarted = true
            handlers.run(.prepare, for: self)
        }
        instance.advance(by: delta)
        handlers.run(.posed, for: self)
        instance.updateWorldTransform(.update)
        handlers.run(.settled, for: self)
    }

    public func finishFrame() {
        handlers.run(.presented, for: self)
    }
}
