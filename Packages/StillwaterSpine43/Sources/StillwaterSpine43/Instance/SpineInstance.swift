import CoreGraphics
import Foundation
import SpineC

/// How a world transform update treats physics constraints.
public enum SpinePhysicsStep: Sendable {
    /// Physics are not updated or applied.
    case none
    /// Physics are reset to the current pose.
    case reset
    /// Physics are advanced and their pose is applied.
    case update
    /// Physics are not advanced, but their last pose is applied.
    case pose

    var raw: spine_physics {
        switch self {
        case .none: SPINE_PHYSICS_NONE
        case .reset: SPINE_PHYSICS_RESET
        case .update: SPINE_PHYSICS_UPDATE
        case .pose: SPINE_PHYSICS_POSE
        }
    }
}

/// One posable, playable copy of a loaded skeleton. Use it from one thread at a time.
public final class SpineInstance {
    public let asset: SpineAsset
    let handle: spine_skeleton_drawable
    let skeletonHandle: spine_skeleton
    let stateHandle: spine_animation_state
    let stateDataHandle: spine_animation_state_data
    let eventsHandle: spine_animation_state_events
    /// Receives results the core writes into a caller-owned array (bounds, coordinate conversions).
    let scratch: spine_array_float

    public init(asset: SpineAsset) {
        self.asset = asset
        // The drawable owns its skeleton, animation state, mix data and event list, and frees them on dispose.
        // Track entries go back to the core's pool on their own right after their dispose event.
        handle = spine_skeleton_drawable_create(asset.dataHandle)
        skeletonHandle = spine_skeleton_drawable_get_skeleton(handle)
        stateHandle = spine_skeleton_drawable_get_animation_state(handle)
        stateDataHandle = spine_skeleton_drawable_get_animation_state_data(handle)
        eventsHandle = spine_skeleton_drawable_get_animation_state_events(handle)
        scratch = spine_array_float_create()
    }

    deinit {
        spine_array_float_dispose(scratch)
        spine_skeleton_drawable_dispose(handle)
    }

    public var skeleton: SpineSkeleton { SpineSkeleton(owner: self) }
    public var playback: SpinePlayback { SpinePlayback(owner: self) }
    public var animations: [SpineAnimation] { asset.animations }

    /// Advances the animations and the physics clock, then poses the bones locally.
    /// World transforms are not updated; bones may be adjusted before ``updateWorldTransform(_:)``.
    public func advance(by delta: Float) {
        spine_animation_state_update(stateHandle, delta)
        _ = spine_animation_state_apply(stateHandle, skeletonHandle)
        spine_skeleton_update(skeletonHandle, delta)
        // Nothing reads the recorded events. Entries named in them may already be recycled,
        // so the list is only cleared, which keeps it from growing.
        spine_animation_state_events_reset(eventsHandle)
    }

    /// Computes world transforms of all bones and applies constraints.
    public func updateWorldTransform(_ physics: SpinePhysicsStep = .update) {
        spine_skeleton_update_world_transform(skeletonHandle, physics.raw)
    }

    /// Moves the instance forward by `delta` seconds in one call: ``advance(by:)``, then
    /// ``updateWorldTransform(_:)``.
    public func step(by delta: Float) {
        advance(by: delta)
        updateWorldTransform()
    }

    /// The first `count` floats the core last wrote into the scratch array, or nil when it wrote fewer.
    func scratchValues(_ count: Int) -> [Float]? {
        guard Int(spine_array_float_size(scratch)) >= count, let values = spine_array_float_buffer(scratch) else {
            return nil
        }
        return Array(UnsafeBufferPointer(start: values, count: count))
    }
}
