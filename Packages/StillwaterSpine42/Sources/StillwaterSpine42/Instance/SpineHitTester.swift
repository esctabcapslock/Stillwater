import CoreGraphics
import SpineCppLite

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
        spine_skeleton_bounds_update(handle, skeleton, 1)
        let count = Int(spine_skeleton_get_num_draw_order(skeleton))
        guard count > 0, let slots = spine_skeleton_get_draw_order(skeleton) else { return [] }
        return (0 ..< count).compactMap { index in
            guard let slot = slots[index],
                  let attachment = spine_slot_get_attachment(slot),
                  let box = spine_attachment_cast_to_bounding_box_attachment(attachment),
                  let polygon = spine_skeleton_bounds_get_polygon(handle, box)
            else { return nil }
            return SpineHitBox(
                name: "\(slotName(slot)) / \(text(spine_attachment_get_name(attachment)))",
                outline: outline(polygon, box: box),
                containsPoint: spine_skeleton_bounds_contains_point(
                    handle,
                    polygon,
                    Float(point.x),
                    Float(point.y)
                ) != 0
            )
        }
    }

    private func outline(_ polygon: spine_polygon, box: spine_bounding_box_attachment) -> [CGPoint] {
        guard let vertices = spine_polygon_get_vertices(polygon) else { return [] }
        // The pooled buffer can be longer than this polygon; the attachment knows how many floats are in use.
        // A bounding box attachment is a vertex attachment, so the handle can be read as one.
        let used = Int(spine_vertex_attachment_get_world_vertices_length(spine_vertex_attachment(OpaquePointer(box))))
        let floats = min(used, Int(spine_polygon_get_num_vertices(polygon)))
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
