import CoreGraphics
import Foundation
import SpineCppLite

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

/// One posable, playable copy of a loaded skeleton.
///
/// Every call must happen on the same thread as rendering: some core queries return values through a buffer
/// shared by the whole process, which the wrappers copy before returning.
public final class SpineInstance {
    public let asset: SpineAsset
    let handle: spine_skeleton_drawable
    let skeletonHandle: spine_skeleton
    let stateHandle: spine_animation_state
    let stateDataHandle: spine_animation_state_data
    let eventsHandle: spine_animation_state_events

    public init(asset: SpineAsset) {
        self.asset = asset
        // The drawable owns its skeleton, animation state, mix data and event list, and frees them on dispose.
        // Its animation state uses manual track entry disposal: an entry goes back to the pool only when
        // disposed explicitly after its dispose event, so entries stay readable until the events are drained.
        handle = spine_skeleton_drawable_create(asset.dataHandle)
        skeletonHandle = spine_skeleton_drawable_get_skeleton(handle)
        stateHandle = spine_skeleton_drawable_get_animation_state(handle)
        stateDataHandle = spine_skeleton_drawable_get_animation_state_data(handle)
        eventsHandle = spine_skeleton_drawable_get_animation_state_events(handle)
    }

    deinit {
        // The state's destructor frees only entries still on a track; entries waiting on a dispose event go first.
        drainEvents()
        spine_skeleton_drawable_dispose(handle)
    }

    public var skeleton: SpineSkeleton { SpineSkeleton(owner: self) }
    public var playback: SpinePlayback { SpinePlayback(owner: self) }
    public var animations: [SpineAnimation] { asset.animations }

    /// Advances the animations and the physics clock, then poses the bones locally.
    /// World transforms are not updated; bones may be adjusted before ``updateWorldTransform(_:)``.
    public func advance(by delta: Float) {
        spine_animation_state_update(stateHandle, delta)
        spine_animation_state_apply(stateHandle, skeletonHandle)
        spine_skeleton_update(skeletonHandle, delta)
        drainEvents()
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

    /// Returns finished track entries to the pool. Without this the entries and the event list would grow forever.
    func drainEvents() {
        let count = spine_animation_state_events_get_num_events(eventsHandle)
        for index in 0 ..< count {
            guard spine_animation_state_events_get_event_type(eventsHandle, index) == SPINE_EVENT_TYPE_DISPOSE,
                  let entry = spine_animation_state_events_get_track_entry(eventsHandle, index)
            else { continue }
            spine_animation_state_dispose_track_entry(stateHandle, entry)
        }
        spine_animation_state_events_reset(eventsHandle)
    }
}
