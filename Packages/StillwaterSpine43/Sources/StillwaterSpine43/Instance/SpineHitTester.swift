import CoreGraphics
import SpineC

/// A bounding box attachment in its current world pose.
public struct SpineHitBox {
    /// "slot / attachment".
    public var name: String
    /// Polygon corners in skeleton coordinates.
    public var outline: [CGPoint]
    /// Whether the tested point lies inside the polygon.
    public var containsPoint: Bool
}

/// Tests points against the bounding box attachments of a skeleton.
public final class SpineHitTester {
    private let handle: spine_skeleton_bounds

    public init() {
        handle = spine_skeleton_bounds_create()
    }

    deinit {
        spine_skeleton_bounds_dispose(handle)
    }

    /// Every visible bounding box in draw order, each tested against `point`. Needs current world transforms.
    public func boxes(in instance: SpineInstance, testing point: CGPoint) -> [SpineHitBox] {
        let skeleton = instance.skeletonHandle
        // Polygons are pooled by the bounds object and stay valid until the next update.
        spine_skeleton_bounds_update(handle, skeleton, true)
        guard let order = spine_skeleton_get_draw_order(skeleton),
              let slots = spine_draw_order_get_applied_pose(order),
              let buffer = spine_array_slot_buffer(slots)
        else { return [] }
        return (0 ..< Int(spine_array_slot_size(slots))).compactMap { index in
            guard let slot = buffer[index],
                  let attachment = spine_slot_pose_get_attachment(spine_slot_get_applied_pose(slot)),
                  let box = Self.boundingBox(attachment),
                  let polygon = spine_skeleton_bounds_get_polygon(handle, box)
            else { return nil }
            return SpineHitBox(
                name: "\(slotName(slot)) / \(text(spine_attachment_get_name(attachment)))",
                outline: outline(polygon),
                containsPoint: spine_skeleton_bounds_contains_point_1(handle, polygon, Float(point.x), Float(point.y))
            )
        }
    }

    /// The cast is unchecked in the core, so the attachment's runtime type is checked first.
    private static func boundingBox(_ attachment: spine_attachment) -> spine_bounding_box_attachment? {
        guard spine_rtti_instance_of(spine_attachment_get_rtti(attachment), spine_bounding_box_attachment_rtti())
        else { return nil }
        return spine_attachment_cast_to_bounding_box_attachment(attachment)
    }

    /// The pooled vertex buffer can be longer than the polygon; its count says how many floats are in use.
    private func outline(_ polygon: spine_polygon) -> [CGPoint] {
        guard let array = spine_polygon_get__vertices(polygon), let vertices = spine_array_float_buffer(array) else {
            return []
        }
        let floats = min(Int(spine_polygon_get__count(polygon)), Int(spine_array_float_size(array)))
        return stride(from: 0, to: floats - 1, by: 2).map { index in
            CGPoint(x: CGFloat(vertices[index]), y: CGFloat(vertices[index + 1]))
        }
    }

    private func slotName(_ slot: spine_slot) -> String {
        text(spine_slot_get_data(slot).flatMap { spine_slot_data_get_name($0) })
    }

    private func text(_ pointer: UnsafePointer<CChar>?) -> String {
        pointer.map { String(cString: $0) } ?? ""
    }
}
