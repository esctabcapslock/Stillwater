import AppKit
import Spine
import SpineiOS
import SpineSwift

struct SpineTouchHit {
    var isHit: Bool
    var targetName: String
    var anchor: CGPoint
    var radius: Float
    var outline: [CGPoint]
}

// swiftlint:disable:next type_body_length
enum SpineHeadHitTesting {
    private static let targetNameHints = ["touch", "hit", "head", "face", "forehead", "pat"]
    static func smoothedPoint(_ target: CGPoint, from previous: CGPoint?, amount: CGFloat = 0.24) -> CGPoint {
        guard let previous else { return target }
        return CGPoint(
            x: previous.x + (target.x - previous.x) * amount,
            y: previous.y + (target.y - previous.y) * amount
        )
    }

    static func viewPoint(fromSkeletonPoint point: CGPoint, controller: Spine.SpineController) -> CGPoint {
        let offsetPoint = controller.fromSkeletonCoordinates(position: point)
        return CGPoint(
            x: offsetPoint.x + controller.viewSize.width / 2,
            y: offsetPoint.y + controller.viewSize.height / 2
        )
    }

    static func viewPoint(fromSkeletonPoint point: CGPoint, controller: SpineiOS.SpineController) -> CGPoint {
        let offsetPoint = controller.fromSkeletonCoordinates(position: point)
        return CGPoint(
            x: offsetPoint.x + controller.viewSize.width / 2,
            y: offsetPoint.y + controller.viewSize.height / 2
        )
    }

    static func moveIKTarget(_ point: CGPoint, named name: String?, in skeleton: Spine.Skeleton) -> Bool {
        guard let name,
              let constraint = skeleton.ikConstraints.first(where: { $0.data.target.name == name })
        else { return false }
        let localPoint: CGPoint
        if let parent = constraint.target.parent {
            let local = parent.worldToLocal(worldX: Float(point.x), worldY: Float(point.y))
            localPoint = CGPoint(x: CGFloat(local.x), y: CGFloat(local.y))
        } else {
            localPoint = point
        }
        constraint.target.x = Float(localPoint.x)
        constraint.target.y = Float(localPoint.y)
        return true
    }

    static func moveIKTarget(_ point: CGPoint, named name: String?, in skeleton: SpineSwift.Skeleton) -> Bool {
        guard let name else { return false }
        var matchingConstraint: SpineSwift.IkConstraint?
        for index in 0 ..< skeleton.constraints.count {
            guard let constraint = skeleton.constraints[index] as? SpineSwift.IkConstraint,
                  (constraint.data as? SpineSwift.IkConstraintData)?.target.name == name else { continue }
            matchingConstraint = constraint
            break
        }
        guard let constraint = matchingConstraint
        else { return false }
        let localPoint: CGPoint
        if let parent = constraint.target.parent {
            let local = parent.appliedPose.worldToLocal(worldX: Float(point.x), worldY: Float(point.y))
            localPoint = CGPoint(x: CGFloat(local.x), y: CGFloat(local.y))
        } else {
            localPoint = point
        }
        constraint.target.pose.x = Float(localPoint.x)
        constraint.target.pose.y = Float(localPoint.y)
        return true
    }

    static func localIKTargetPosition(named name: String?, in skeleton: Spine.Skeleton) -> CGPoint? {
        guard let name,
              let target = skeleton.ikConstraints.first(where: { $0.data.target.name == name })?.target
        else { return nil }
        return CGPoint(x: CGFloat(target.x), y: CGFloat(target.y))
    }

    static func localIKTargetPosition(named name: String?, in skeleton: SpineSwift.Skeleton) -> CGPoint? {
        guard let name else { return nil }
        for index in 0 ..< skeleton.constraints.count {
            guard let constraint = skeleton.constraints[index] as? SpineSwift.IkConstraint,
                  (constraint.data as? SpineSwift.IkConstraintData)?.target.name == name else { continue }
            return CGPoint(x: CGFloat(constraint.target.pose.x), y: CGFloat(constraint.target.pose.y))
        }
        return nil
    }

    static func setLocalIKTargetPosition(_ point: CGPoint, named name: String?, in skeleton: Spine.Skeleton) {
        guard let name,
              let target = skeleton.ikConstraints.first(where: { $0.data.target.name == name })?.target
        else { return }
        target.x = Float(point.x)
        target.y = Float(point.y)
    }

    static func setLocalIKTargetPosition(_ point: CGPoint, named name: String?, in skeleton: SpineSwift.Skeleton) {
        guard let name else { return }
        for index in 0 ..< skeleton.constraints.count {
            guard let constraint = skeleton.constraints[index] as? SpineSwift.IkConstraint,
                  (constraint.data as? SpineSwift.IkConstraintData)?.target.name == name else { continue }
            constraint.target.pose.x = Float(point.x)
            constraint.target.pose.y = Float(point.y)
            return
        }
    }

    static func restoreIKTarget(_ point: CGPoint?, named name: String?, in skeleton: Spine.Skeleton) {
        guard let point,
              let current = localIKTargetPosition(named: name, in: skeleton) else { return }
        let returned = smoothedPoint(point, from: current, amount: 0.18)
        setLocalIKTargetPosition(returned, named: name, in: skeleton)
    }

    static func restoreIKTarget(_ point: CGPoint?, named name: String?, in skeleton: SpineSwift.Skeleton) {
        guard let point,
              let current = localIKTargetPosition(named: name, in: skeleton) else { return }
        let returned = smoothedPoint(point, from: current, amount: 0.18)
        setLocalIKTargetPosition(returned, named: name, in: skeleton)
    }

    @discardableResult
    static func moveTarget(_ point: CGPoint, named name: String?, in skeleton: Spine.Skeleton) -> Bool {
        guard let name, let bone = skeleton.findBone(boneName: name) else { return false }
        if let parent = bone.parent {
            let local = parent.worldToLocal(worldX: Float(point.x), worldY: Float(point.y))
            bone.x = local.x
            bone.y = local.y
        } else {
            bone.x = Float(point.x)
            bone.y = Float(point.y)
        }
        return true
    }

    @discardableResult
    static func moveTarget(_ point: CGPoint, named name: String?, in skeleton: SpineSwift.Skeleton) -> Bool {
        guard let name, let bone = skeleton.findBone(name) else { return false }
        if let parent = bone.parent {
            let local = parent.appliedPose.worldToLocal(worldX: Float(point.x), worldY: Float(point.y))
            bone.appliedPose.x = local.x
            bone.appliedPose.y = local.y
        } else {
            bone.appliedPose.x = Float(point.x)
            bone.appliedPose.y = Float(point.y)
        }
        return true
    }

    static func hit(_ point: CGPoint, skeleton: Spine.Skeleton, bounds: Spine.SkeletonBounds) -> SpineTouchHit {
        bounds.update(skeleton: skeleton, updateAabb: true)
        let candidates = skeleton.drawOrder.compactMap { slot -> (String, Spine.BoundingBoxAttachment)? in
            guard let wrapper = slot.attachment,
                  let attachment = wrapper.castToBoundingBoxAttachment() else { return nil }
            return ("\(slot.data.name ?? "") / \(wrapper.name ?? "")", attachment)
        }
        var firstAreaMiss: SpineTouchHit?
        for candidate in prioritized(candidates) {
            let polygon = bounds.getPolygon(attachment: candidate.1)
            let points = polygon.vertices.compactMap { $0 }
            let vertices = stride(from: 0, to: points.count - 1, by: 2).map { index in
                CGPoint(x: CGFloat(points[index]), y: CGFloat(points[index + 1]))
            }
            let centroid = polygonCentroid(vertices)
            let result = SpineTouchHit(
                isHit: bounds.containsPoint(polygon: polygon, x: Float(point.x), y: Float(point.y)),
                targetName: candidate.0,
                anchor: centroid,
                radius: 0,
                outline: vertices
            )
            if result.isHit { return result }
            if firstAreaMiss == nil { firstAreaMiss = result }
        }
        if let firstAreaMiss { return firstAreaMiss }
        return SpineTouchHit(
            isHit: false,
            targetName: "No Spine bounding box",
            anchor: point,
            radius: 0,
            outline: []
        )
    }

    static func hit(
        _ point: CGPoint,
        skeleton: SpineSwift.Skeleton,
        bounds: SpineSwift.SkeletonBounds
    ) -> SpineTouchHit {
        bounds.update(skeleton, true)
        var candidates: [(String, SpineSwift.BoundingBoxAttachment)] = []
        let drawOrder = skeleton.drawOrder.appliedPose
        for index in 0 ..< drawOrder.count {
            guard let slot = drawOrder[index],
                  let attachment = slot.appliedPose.attachment as? SpineSwift.BoundingBoxAttachment else { continue }
            candidates.append(("\(slot.data.name) / \(attachment.name)", attachment))
        }
        var firstAreaMiss: SpineTouchHit?
        for candidate in prioritized(candidates) {
            guard let polygon = bounds.getPolygon(candidate.1) else { continue }
            let vertices = (0 ..< polygon.vertices.count / 2).map { index in
                CGPoint(x: CGFloat(polygon.vertices[index * 2]), y: CGFloat(polygon.vertices[index * 2 + 1]))
            }
            let result = SpineTouchHit(
                isHit: bounds.containsPoint(polygon, Float(point.x), Float(point.y)),
                targetName: candidate.0,
                anchor: polygonCentroid(vertices),
                radius: 0,
                outline: vertices
            )
            if result.isHit { return result }
            if firstAreaMiss == nil { firstAreaMiss = result }
        }
        if let firstAreaMiss { return firstAreaMiss }
        return SpineTouchHit(
            isHit: false,
            targetName: "No Spine bounding box",
            anchor: point,
            radius: 0,
            outline: []
        )
    }

    static func colliderOverlays(
        profile: LobbyInteractionProfile,
        selectedRigID: Int64?,
        skeleton _: Spine.Skeleton,
        controller: Spine.SpineController
    ) -> [SpineColliderDebugShape] {
        let rigShapes: [SpineColliderDebugShape] = profile.hitPriorityRigs.compactMap { rig in
            let points = rig.colliderCornersInSkeletonLocal().map {
                viewPoint(fromSkeletonPoint: $0, controller: controller)
            }
            guard points.count == 4 else { return nil }
            return SpineColliderDebugShape(
                name: rig.gameObject,
                points: points,
                isHit: rig.pathID == selectedRigID,
                depth: rig.uiWidget?.depth ?? 0
            )
        }
        return rigShapes + bodyTouchOverlays(
            profile.bodyTouches,
            destination: profile.hitPriorityRigs.first?.skeletonRootTransformPath ?? [],
            controller: controller
        )
    }

    static func colliderOverlays(
        profile: LobbyInteractionProfile,
        selectedRigID: Int64?,
        skeleton _: SpineSwift.Skeleton,
        controller: SpineiOS.SpineController
    ) -> [SpineColliderDebugShape] {
        let rigShapes: [SpineColliderDebugShape] = profile.hitPriorityRigs.compactMap { rig in
            let points = rig.colliderCornersInSkeletonLocal().map {
                viewPoint(fromSkeletonPoint: $0, controller: controller)
            }
            guard points.count == 4 else { return nil }
            return SpineColliderDebugShape(
                name: rig.gameObject,
                points: points,
                isHit: rig.pathID == selectedRigID,
                depth: rig.uiWidget?.depth ?? 0
            )
        }
        return rigShapes + bodyTouchOverlays(
            profile.bodyTouches,
            destination: profile.hitPriorityRigs.first?.skeletonRootTransformPath ?? [],
            controller: controller
        )
    }

    private static func bodyTouchOverlays(
        _ bodyTouches: [LobbyInteractionProfile.BodyTouch],
        destination: [LobbyInteractionProfile.TransformRecord],
        controller: Spine.SpineController
    ) -> [SpineColliderDebugShape] {
        bodyTouches.compactMap { bodyTouch in
            let points = bodyTouch.colliderCornersInSkeletonLocal(using: destination).map {
                viewPoint(fromSkeletonPoint: $0, controller: controller)
            }
            guard points.count == 4 else { return nil }
            return SpineColliderDebugShape(
                name: bodyTouch.gameObject,
                points: points,
                isHit: false,
                depth: bodyTouch.uiWidget.depth
            )
        }
    }

    private static func bodyTouchOverlays(
        _ bodyTouches: [LobbyInteractionProfile.BodyTouch],
        destination: [LobbyInteractionProfile.TransformRecord],
        controller: SpineiOS.SpineController
    ) -> [SpineColliderDebugShape] {
        bodyTouches.compactMap { bodyTouch in
            let points = bodyTouch.colliderCornersInSkeletonLocal(using: destination).map {
                viewPoint(fromSkeletonPoint: $0, controller: controller)
            }
            guard points.count == 4 else { return nil }
            return SpineColliderDebugShape(
                name: bodyTouch.gameObject,
                points: points,
                isHit: false,
                depth: bodyTouch.uiWidget.depth
            )
        }
    }

    private static func prioritized<Attachment>(_ candidates: [(String, Attachment)]) -> [(String, Attachment)] {
        candidates.sorted { lhs, rhs in
            let lhsName = lhs.0.lowercased()
            let rhsName = rhs.0.lowercased()
            let lhsPriority = targetNameHints.firstIndex { lhsName.contains($0) } ?? targetNameHints.count
            let rhsPriority = targetNameHints.firstIndex { rhsName.contains($0) } ?? targetNameHints.count
            return lhsPriority < rhsPriority
        }
    }

    private static func polygonCentroid(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let total = points.reduce(CGPoint.zero) { partial, point in
            CGPoint(x: partial.x + point.x, y: partial.y + point.y)
        }
        return CGPoint(x: total.x / CGFloat(points.count), y: total.y / CGFloat(points.count))
    }
}
