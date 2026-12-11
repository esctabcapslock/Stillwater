import AppKit
import StillwaterSpineMetal

struct SpineTouchHit {
    var isHit: Bool
    var targetName: String
    var anchor: CGPoint
    var radius: Float
    var outline: [CGPoint]
}

/// A bounding box of the skeleton, already tested against the pointer by the runtime.
struct SpineTouchCandidate {
    var name: String
    var outline: [CGPoint]
    var containsPoint: Bool
}

enum SpineHeadHitTesting {
    private static let targetNameHints = ["touch", "hit", "head", "face", "forehead", "pat"]

    @MainActor
    static func viewPoint(fromSkeletonPoint point: CGPoint, controller: SpineFrameDriver) -> CGPoint {
        controller.viewPoint(fromSkeleton: point)
    }

    /// The first box containing the point, trying boxes whose names suggest a touch area first.
    static func hit(_ point: CGPoint, candidates: [SpineTouchCandidate]) -> SpineTouchHit {
        var firstAreaMiss: SpineTouchHit?
        for candidate in prioritized(candidates.map { ($0.name, $0) }) {
            let result = SpineTouchHit(
                isHit: candidate.1.containsPoint,
                targetName: candidate.0,
                anchor: polygonCentroid(candidate.1.outline),
                radius: 0,
                outline: candidate.1.outline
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

    @MainActor
    static func colliderOverlays(
        profile: LobbyInteractionProfile,
        selectedRigID: Int64?,
        controller: SpineFrameDriver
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

    @MainActor
    private static func bodyTouchOverlays(
        _ bodyTouches: [LobbyInteractionProfile.BodyTouch],
        destination: [LobbyInteractionProfile.TransformRecord],
        controller: SpineFrameDriver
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
