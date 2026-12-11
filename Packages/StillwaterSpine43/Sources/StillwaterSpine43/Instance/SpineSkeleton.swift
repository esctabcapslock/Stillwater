import CoreGraphics
import SpineC

/// The bone hierarchy and pose of one instance. Coordinates are skeleton units with y pointing down,
/// the core's default orientation.
public struct SpineSkeleton {
    let owner: SpineInstance

    private var handle: spine_skeleton { owner.skeletonHandle }

    public func bone(named name: String) -> SpineBone? {
        spine_skeleton_find_bone(handle, name).map { SpineBone(owner: owner, handle: $0) }
    }

    /// Resets bones, constraints and slots to the setup pose.
    public func resetToSetupPose() {
        spine_skeleton_setup_pose(handle)
    }

    /// The box around all visible attachments in the current world pose.
    public var bounds: CGRect {
        spine_skeleton_get_bounds(handle, owner.scratch)
        guard let values = owner.scratchValues(4) else { return .null }
        return CGRect(
            x: CGFloat(values[0]),
            y: CGFloat(values[1]),
            width: CGFloat(values[2]),
            height: CGFloat(values[3])
        )
    }
}

/// A bone. Its local pose is what animations and this app set; the applied pose is that pose after
/// constraints, which the core rebuilds from the local pose on every world transform update.
public struct SpineBone {
    let owner: SpineInstance
    let handle: spine_bone

    public var name: String? {
        spine_bone_get_data(handle).flatMap { spine_bone_data_get_name($0) }.map { String(cString: $0) }
    }

    public var parent: SpineBone? {
        spine_bone_get_parent(handle).map { SpineBone(owner: owner, handle: $0) }
    }

    /// Position relative to the parent bone, in the local pose.
    public var localPosition: CGPoint {
        get {
            let pose = spine_bone_get_pose(handle)
            return CGPoint(x: CGFloat(spine_bone_pose_get_x(pose)), y: CGFloat(spine_bone_pose_get_y(pose)))
        }
        nonmutating set {
            let pose = spine_bone_get_pose(handle)
            spine_bone_pose_set_x(pose, Float(newValue.x))
            spine_bone_pose_set_y(pose, Float(newValue.y))
        }
    }

    /// Position in skeleton coordinates from the last world transform update.
    public var worldPosition: CGPoint {
        let applied = spine_bone_get_applied_pose(handle)
        return CGPoint(
            x: CGFloat(spine_bone_pose_get_world_x(applied)),
            y: CGFloat(spine_bone_pose_get_world_y(applied))
        )
    }

    /// Converts a skeleton-space point into this bone's local space, using the last world transform update.
    public func localPoint(fromWorld point: CGPoint) -> CGPoint {
        let applied = spine_bone_get_applied_pose(handle)
        spine_bone_pose_world_to_local_v(applied, Float(point.x), Float(point.y), owner.scratch)
        guard let values = owner.scratchValues(2) else { return point }
        return CGPoint(x: CGFloat(values[0]), y: CGFloat(values[1]))
    }
}
