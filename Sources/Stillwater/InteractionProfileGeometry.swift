import Foundation

enum TransformPath {
    static func skeletonRootScale(
        in destination: [LobbyInteractionProfile.TransformRecord]
    ) -> CGPoint {
        guard let root = destination.first else { return CGPoint(x: 1, y: 1) }
        return CGPoint(x: root.localScale.x, y: root.localScale.y)
    }

    static func convertColliderPoint(
        _ point: CGPoint,
        from source: [LobbyInteractionProfile.TransformRecord],
        to destination: [LobbyInteractionProfile.TransformRecord]
    ) -> CGPoint? {
        let commonCount = zip(source.reversed(), destination.reversed())
            .prefix { $0.pathID == $1.pathID }
            .count
        guard commonCount > 0 else { return nil }
        let sourceExclusive = source.count - commonCount
        let destinationExclusive = destination.count - commonCount
        var result = point
        for transform in source.prefix(sourceExclusive) {
            result = transform.applying(to: result)
        }
        // Convert from the shared scene root through the destination transform path.
        for transform in destination.prefix(destinationExclusive).reversed() {
            guard let converted = transform.inverting(result) else { return nil }
            result = converted
        }
        return result
    }

    static func colliderToBoneScale(
        from source: [LobbyInteractionProfile.TransformRecord],
        to destination: [LobbyInteractionProfile.TransformRecord]
    ) -> Double? {
        guard let origin = convertColliderPoint(.zero, from: source, to: destination),
              let horizontal = convertColliderPoint(
                  CGPoint(x: 1, y: 0), from: source, to: destination
              ),
              let vertical = convertColliderPoint(
                  CGPoint(x: 0, y: 1), from: source, to: destination
              ) else { return nil }
        let horizontalScale = hypot(horizontal.x - origin.x, horizontal.y - origin.y)
        let verticalScale = hypot(vertical.x - origin.x, vertical.y - origin.y)
        return Double((horizontalScale + verticalScale) / 2)
    }
}

extension LobbyInteractionProfile.TransformRecord {
    var rotationRadians: CGFloat {
        atan2(
            2 * (localRotation.w * localRotation.z + localRotation.x * localRotation.y),
            1 - 2 * (localRotation.y * localRotation.y + localRotation.z * localRotation.z)
        )
    }

    func applying(to point: CGPoint) -> CGPoint {
        let scaledX = point.x * localScale.x
        let scaledY = point.y * localScale.y
        let angle = rotationRadians
        return CGPoint(
            x: localPosition.x + cos(angle) * scaledX - sin(angle) * scaledY,
            y: localPosition.y + sin(angle) * scaledX + cos(angle) * scaledY
        )
    }

    func inverting(_ point: CGPoint) -> CGPoint? {
        let translatedX = point.x - localPosition.x
        let translatedY = point.y - localPosition.y
        let angle = rotationRadians
        let rotatedX = cos(angle) * translatedX + sin(angle) * translatedY
        let rotatedY = -sin(angle) * translatedX + cos(angle) * translatedY
        guard abs(localScale.x) > 0.000_001, abs(localScale.y) > 0.000_001 else { return nil }
        return CGPoint(x: rotatedX / localScale.x, y: rotatedY / localScale.y)
    }
}

struct InteractionProfileDetails {
    let directoryName: String
    let fileNames: [String]
    let rigCount: Int
    let rigs: [InteractionRigDetails]
    let clipCount: Int

    var hasCompleteColliderTransforms: Bool {
        rigs.allSatisfy(\.hasColliderTransform)
    }
}

struct InteractionRigDetails: Identifiable {
    var id: String { "\(objectName):\(boneName)" }
    let objectName: String
    let boneName: String
    let colliderWidth: Double
    let colliderHeight: Double
    let colliderScaleFactor: Double
    let colliderCenter: String?
    let colliderState: String?
    let gameObjectActive: Bool?
    let hasColliderTransform: Bool
    let gameObjectTransformCount: Int
    let widgetSummary: String?
    let pressClip: String?
    let releaseClip: String?
}
