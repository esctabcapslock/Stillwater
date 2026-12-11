import CoreGraphics
import SpineCppLite

/// The bone hierarchy and pose of one instance. Coordinates are skeleton units with y pointing down,
/// which is the orientation the core is switched to whenever it loads skeleton data.
public struct SpineSkeleton {
    let owner: SpineInstance

    private var handle: spine_skeleton { owner.skeletonHandle }

    public func bone(named name: String) -> SpineBone? {
        spine_skeleton_find_bone(handle, name).map { SpineBone(owner: owner, handle: $0) }
    }

    /// Resets bones, constraints and slots to the setup pose.
    public func resetToSetupPose() {
        spine_skeleton_set_to_setup_pose(handle)
    }

    /// The box around all visible attachments in the current world pose.
    public var bounds: CGRect {
        // The core returns a process-wide buffer that the next call overwrites; copy it at once.
        guard let box = spine_skeleton_get_bounds(handle) else { return .null }
        return CGRect(
            x: CGFloat(spine_bounds_get_x(box)),
            y: CGFloat(spine_bounds_get_y(box)),
            width: CGFloat(spine_bounds_get_width(box)),
            height: CGFloat(spine_bounds_get_height(box))
        )
    }
}

public struct SpineBone {
    let owner: SpineInstance
    let handle: spine_bone

    public var name: String? {
        spine_bone_get_data(handle).flatMap { spine_bone_data_get_name($0) }.map { String(cString: $0) }
    }

    public var parent: SpineBone? {
        spine_bone_get_parent(handle).map { SpineBone(owner: owner, handle: $0) }
    }

    /// Position relative to the parent bone.
    public var localPosition: CGPoint {
        get { CGPoint(x: CGFloat(spine_bone_get_x(handle)), y: CGFloat(spine_bone_get_y(handle))) }
        nonmutating set {
            spine_bone_set_x(handle, Float(newValue.x))
            spine_bone_set_y(handle, Float(newValue.y))
        }
    }

    /// Position in skeleton coordinates from the last world transform update.
    public var worldPosition: CGPoint {
        CGPoint(x: CGFloat(spine_bone_get_world_x(handle)), y: CGFloat(spine_bone_get_world_y(handle)))
    }

    /// Converts a skeleton-space point into this bone's local space.
    public func localPoint(fromWorld point: CGPoint) -> CGPoint {
        // The core returns a process-wide buffer that the next call overwrites; copy it at once.
        guard let vector = spine_bone_world_to_local(handle, Float(point.x), Float(point.y)) else { return point }
        return CGPoint(x: CGFloat(spine_vector_get_x(vector)), y: CGFloat(spine_vector_get_y(vector)))
    }
}
