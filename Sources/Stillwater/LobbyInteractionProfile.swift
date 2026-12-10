import Foundation

// swiftlint:disable nesting
// swiftlint:disable:next type_body_length
struct LobbyInteractionProfile {
    let dragRigs: [DragRig]
    let clips: [String: LobbyClip]
    let sceneLayout: SceneLayout?
    var bodyTouches: [BodyTouch] = []

    // swiftlint:disable identifier_name
    struct Vector: Decodable {
        var x: Double
        var y: Double
        var z = 0.0
    }

    struct Rotation: Decodable {
        var x: Double
        var y: Double
        var z: Double
        var w: Double
    }

    struct TransformRecord: Decodable {
        var name: String
        var pathID: Int64
        var localPosition: Vector
        var localRotation: Rotation
        var localScale: Vector

        enum CodingKeys: String, CodingKey {
            case name
            case pathID = "path_id"
            case localPosition
            case localRotation
            case localScale
        }
    }

    struct SceneLayout {
        var skeletonRootName: String
        var mostWideScale: Double
        var mostNarrowScale: Double

        func aspectScale(for aspect: CGFloat) -> CGFloat {
            let standardAspect = 2.0555556
            let narrowAspect = 1.3333334
            let wideAspect = 2.1666667
            let amount: Double
            let scaleRange: Double
            if aspect >= standardAspect {
                amount = min(1, max(0, (Double(aspect) - standardAspect) / (wideAspect - standardAspect)))
                scaleRange = mostWideScale - 1
            } else {
                amount = min(1, max(0, (standardAspect - Double(aspect)) / (standardAspect - narrowAspect)))
                scaleRange = mostNarrowScale - 1
            }
            return CGFloat(1 + amount * scaleRange)
        }
    }

    private struct LobbyBackground: Decodable {
        var skeletonRoot: SkeletonRoot
        var uiManualScaleByAspect: AspectScale
    }

    private struct SkeletonRoot: Decodable {
        var gameObject: String
    }

    private struct AspectScale: Decodable {
        var mostWideScale: Double
        var mostNarrowScale: Double
    }

    struct ColliderDetail: Decodable {
        var enabled: Bool
        var isTrigger: Bool
    }

    struct BodyTouch: Decodable {
        var gameObject: String
        var gameObjectActive: Bool
        var boxCollider: Vector
        var boxColliderCenter: Vector
        var boxColliderDetail: ColliderDetail
        var uiWidget: UIWidget
        var transformChain: [TransformRecord]

        func colliderCornersInSkeletonLocal(
            using destination: [TransformRecord]
        ) -> [CGPoint] {
            guard gameObjectActive, boxColliderDetail.enabled, uiWidget.enabled == 1 else { return [] }
            let halfWidth = boxCollider.x / 2
            let halfHeight = boxCollider.y / 2
            let center = CGPoint(x: boxColliderCenter.x, y: boxColliderCenter.y)
            let corners = [
                CGPoint(x: center.x - halfWidth, y: center.y - halfHeight),
                CGPoint(x: center.x + halfWidth, y: center.y - halfHeight),
                CGPoint(x: center.x + halfWidth, y: center.y + halfHeight),
                CGPoint(x: center.x - halfWidth, y: center.y + halfHeight)
            ]
            let converted = corners.compactMap { point in
                TransformPath.convertColliderPoint(
                    point,
                    from: transformChain,
                    to: destination
                )
            }
            guard converted.count == 4 else { return [] }
            let rootScale = TransformPath.skeletonRootScale(in: destination)
            return converted.map {
                CGPoint(x: $0.x * rootScale.x, y: -$0.y * rootScale.y)
            }
        }
    }

    struct UIWidget: Decodable {
        var width: Double
        var height: Double
        var pivot: Int
        var depth: Int
        var enabled: Int
    }

    // swiftlint:enable identifier_name

    struct Reference: Decodable {
        var mPathID: Int64

        enum CodingKeys: String, CodingKey {
            case mPathID = "m_PathID"
        }
    }

    private struct NamedValue: Decodable {
        var name: String?
    }

    struct DragRig: Decodable {
        var pathID: Int64
        var gameObject: String
        var bone: String
        var boxCollider: Vector
        var boxColliderCenter: Vector?
        var boxColliderDetail: ColliderDetail?
        var gameObjectActive: Bool?
        var gameObjectChain: [TransformRecord]?
        var boneChain: [TransformRecord]?
        var uiWidget: UIWidget?
        var origLocalPos: Vector
        var boneCenterOffset: Vector
        var minLocalPos: Vector
        var maxLocalPos: Vector
        var followDragSpeed01: Double
        var followReleaseSpeed01: Double
        var triggerDelay: Double
        var ingClipRef: Reference
        var endClipRef: Reference
        var enabled: Int

        enum CodingKeys: String, CodingKey {
            case pathID = "path_id"
            case gameObject
            case bone
            case boxCollider
            case boxColliderCenter
            case boxColliderDetail
            case gameObjectActive
            case gameObjectChain
            case boneChain
            case uiWidget
            case origLocalPos
            case boneCenterOffset
            case minLocalPos
            case maxLocalPos
            case followDragSpeed01
            case followReleaseSpeed01
            case triggerDelay
            case ingClipRef
            case endClipRef
            case enabled
        }

        var hasExactColliderTransform: Bool {
            boxCollider.x > 0
                && boxCollider.y > 0
                && boxColliderCenter != nil
                && gameObjectChain?.isEmpty == false
                && boneChain?.isEmpty == false
                && gameObjectActive == true
                && boxColliderDetail?.enabled == true
                && uiWidget?.enabled == 1
        }

        var colliderScaleFactor: Double {
            guard let gameObjectChain, let boneChain else { return 1 }
            return TransformPath.colliderToBoneScale(
                from: gameObjectChain,
                to: boneChain
            ) ?? 1
        }

        func containsCollider(pointerInSkeletonLocal point: CGPoint) -> Bool {
            let corners = colliderCornersInSkeletonLocal()
            guard corners.count == 4 else { return false }
            return Self.contains(point, in: corners)
        }

        func colliderCornersInBoneLocal() -> [CGPoint] {
            guard hasExactColliderTransform,
                  let boxColliderCenter,
                  let gameObjectChain,
                  let boneChain
            else { return [] }
            let halfWidth = boxCollider.x / 2
            let halfHeight = boxCollider.y / 2
            let corners = [
                CGPoint(x: boxColliderCenter.x - halfWidth, y: boxColliderCenter.y - halfHeight),
                CGPoint(x: boxColliderCenter.x + halfWidth, y: boxColliderCenter.y - halfHeight),
                CGPoint(x: boxColliderCenter.x + halfWidth, y: boxColliderCenter.y + halfHeight),
                CGPoint(x: boxColliderCenter.x - halfWidth, y: boxColliderCenter.y + halfHeight)
            ]
            let converted = corners.compactMap {
                TransformPath.convertColliderPoint($0, from: gameObjectChain, to: boneChain)
            }
            guard converted.count == 4 else { return [] }
            // Preserve the full collider after applying the exported transform hierarchy.
            return converted
        }

        func colliderCornersInSkeletonLocal() -> [CGPoint] {
            guard hasExactColliderTransform,
                  let boxColliderCenter,
                  let gameObjectChain,
                  let destination = skeletonRootTransformPath else { return [] }
            let halfWidth = boxCollider.x / 2
            let halfHeight = boxCollider.y / 2
            let corners = [
                CGPoint(x: boxColliderCenter.x - halfWidth, y: boxColliderCenter.y - halfHeight),
                CGPoint(x: boxColliderCenter.x + halfWidth, y: boxColliderCenter.y - halfHeight),
                CGPoint(x: boxColliderCenter.x + halfWidth, y: boxColliderCenter.y + halfHeight),
                CGPoint(x: boxColliderCenter.x - halfWidth, y: boxColliderCenter.y + halfHeight)
            ]
            let converted = corners.compactMap {
                TransformPath.convertColliderPoint($0, from: gameObjectChain, to: destination)
            }
            guard converted.count == 4 else { return [] }
            let rootScale = TransformPath.skeletonRootScale(in: destination)
            return converted.map {
                CGPoint(x: $0.x * rootScale.x, y: -$0.y * rootScale.y)
            }
        }

        var skeletonRootTransformPath: [TransformRecord]? {
            guard let boneChain,
                  let rootIndex = boneChain.firstIndex(where: { $0.name.hasSuffix("_home") })
            else { return nil }
            return Array(boneChain[rootIndex...])
        }

        private static func contains(_ point: CGPoint, in polygon: [CGPoint]) -> Bool {
            guard polygon.count >= 3 else { return false }
            var isInside = false
            var previous = polygon.count - 1
            for current in polygon.indices {
                let first = polygon[current]
                let second = polygon[previous]
                let crosses = (first.y > point.y) != (second.y > point.y)
                let crossingX = (second.x - first.x) * (point.y - first.y)
                    / (second.y - first.y) + first.x
                if crosses, point.x < crossingX { isInside.toggle() }
                previous = current
            }
            return isInside
        }
    }

    struct LobbyClip: Decodable {
        var pathID: Int64
        var clipName: String
        var track: Int
        var loop: Int
        var isTrackMainIdle: Bool
        var useDefaultIntroMix: Bool
        var introMix: Double
        var useDefaultOutroMix: Bool
        var outroMix: Double
        var outroStartOffset: Double
        var nextClipObject: String?
        var finishMode: String?
        var syncPlayClipObjects: [String] = []

        enum CodingKeys: String, CodingKey {
            case pathID = "path_id"
            case clipName = "ClipName"
            case track = "Track"
            case loop = "Loop"
            case isTrackMainIdle = "IsTrackMainIdle"
            case useDefaultIntroMix = "UseDefaultIntroMix"
            case introMix = "IntroMix"
            case useDefaultOutroMix = "UseDefaultOutroMix"
            case outroMix = "OutroMix"
            case outroStartOffset = "OutroStartOffset"
            case nextClipObject = "NextClipObject"
            case finishMode = "FinishMode"
            case syncPlayClipObjects = "SyncPlayClipObjects"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            pathID = try container.decode(Int64.self, forKey: .pathID)
            clipName = try container.decode(String.self, forKey: .clipName)
            track = try container.decode(Int.self, forKey: .track)
            loop = try container.decode(Int.self, forKey: .loop)
            isTrackMainIdle = try (container.decodeIfPresent(Int.self, forKey: .isTrackMainIdle) ?? 0) != 0
            useDefaultIntroMix = try (container.decodeIfPresent(Int.self, forKey: .useDefaultIntroMix) ?? 1) != 0
            introMix = try container.decodeIfPresent(Double.self, forKey: .introMix) ?? 0
            useDefaultOutroMix = try (container.decodeIfPresent(Int.self, forKey: .useDefaultOutroMix) ?? 1) != 0
            outroMix = try container.decodeIfPresent(Double.self, forKey: .outroMix) ?? 0
            outroStartOffset = try container.decodeIfPresent(Double.self, forKey: .outroStartOffset) ?? 0
            nextClipObject = try container.decodeIfPresent(String.self, forKey: .nextClipObject)
            if let mode = try container.decodeIfPresent(NamedValue.self, forKey: .finishMode) {
                finishMode = mode.name
            } else {
                finishMode = nil
            }
            syncPlayClipObjects = try container.decodeIfPresent([String].self, forKey: .syncPlayClipObjects) ?? []
        }

        func transitionMixDuration(from outgoing: LobbyClip?) -> Float? {
            if !useDefaultIntroMix { return Float(introMix) }
            if let outgoing, !outgoing.useDefaultOutroMix { return Float(outgoing.outroMix) }
            return nil
        }
    }

    static func discover(for skeletonURL: URL) -> URL? {
        let characterName = skeletonURL.deletingPathExtension().lastPathComponent.lowercased()
        var ancestor = skeletonURL.deletingLastPathComponent()
        for _ in 0 ..< 12 {
            let candidates = [
                ancestor,
                ancestor.appendingPathComponent("spineclip_export", isDirectory: true)
                    .appendingPathComponent(characterName, isDirectory: true),
                ancestor.appendingPathComponent(characterName, isDirectory: true)
            ]
            if let match = candidates.first(where: hasDragRig) { return match }
            let parent = ancestor.deletingLastPathComponent()
            guard parent.path != ancestor.path else { break }
            ancestor = parent
        }
        return nil
    }

    static func hasDragRig(at directory: URL) -> Bool {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return false }
        return files.contains {
            $0.lastPathComponent.hasPrefix("DragIK_") && canDecodeDragRigs(at: $0)
        } || files.contains { canDecodeDragRigs(at: $0) }
    }

    private static func canDecodeDragRigs(at file: URL) -> Bool {
        guard file.pathExtension.lowercased() == "json",
              let data = try? Data(contentsOf: file),
              let rigs = try? JSONDecoder().decode([DragRig].self, from: data) else { return false }
        return !rigs.isEmpty
    }

    static func load(from directory: URL) throws -> LobbyInteractionProfile {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let decoder = JSONDecoder()
        var rigs: [DragRig] = []
        var clips: [String: LobbyClip] = [:]
        var sceneLayout: SceneLayout?
        var bodyTouches: [BodyTouch] = []
        for file in files where file.pathExtension.lowercased() == "json" {
            let data = try Data(contentsOf: file)
            if let records = try? decoder.decode([DragRig].self, from: data) {
                rigs += records.filter { $0.enabled != 0 }
            } else if let records = try? decoder.decode([BodyTouch].self, from: data) {
                bodyTouches += records
            } else if let records = try? decoder.decode([LobbyClip].self, from: data) {
                for clip in records { clips["\(clip.pathID)"] = clip }
            } else if let records = try? decoder.decode([LobbyBackground].self, from: data),
                      let background = records.first
            {
                sceneLayout = SceneLayout(
                    skeletonRootName: background.skeletonRoot.gameObject,
                    mostWideScale: background.uiManualScaleByAspect.mostWideScale,
                    mostNarrowScale: background.uiManualScaleByAspect.mostNarrowScale
                )
            }
        }
        guard !rigs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return LobbyInteractionProfile(
            dragRigs: rigs,
            clips: clips,
            sceneLayout: sceneLayout,
            bodyTouches: bodyTouches
        )
    }

    func sceneCameraBounds(viewportSize: CGSize, backingScale: CGFloat) -> CGRect? {
        guard let sceneLayout,
              let transform = dragRigs.lazy.compactMap(\.gameObjectChain).flatMap({ $0 })
                  .first(where: { $0.name == sceneLayout.skeletonRootName })
        else { return nil }

        let aspect = max(0.01, viewportSize.width / max(1, viewportSize.height))
        let aspectScale = sceneLayout.aspectScale(for: aspect)
        let screenHeightPixels = viewportSize.height * max(1, backingScale)
        let activeHeightPixels = min(1440, max(720, screenHeightPixels))
        let cameraHeight = activeHeightPixels / aspectScale
        let cameraWidth = cameraHeight * aspect
        let center = CGPoint(
            x: CGFloat(-transform.localPosition.x),
            y: CGFloat(-transform.localPosition.y)
        )
        return CGRect(
            x: center.x - cameraWidth / 2,
            y: center.y - cameraHeight / 2,
            width: cameraWidth,
            height: cameraHeight
        )
    }

    func clip(for reference: Reference) -> LobbyClip? { clips["\(reference.mPathID)"] }

    var hitPriorityRigs: [DragRig] {
        dragRigs.filter(\.hasExactColliderTransform).sorted {
            let lhsName = $0.gameObject.lowercased()
            let rhsName = $1.gameObject.lowercased()
            let lhsPriority = lhsName.contains("hairpat") ? 0 : lhsName.contains("eyeik") ? 1 : 2
            let rhsPriority = rhsName.contains("hairpat") ? 0 : rhsName.contains("eyeik") ? 1 : 2
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
            return $0.boxCollider.x * $0.boxCollider.y < $1.boxCollider.x * $1.boxCollider.y
        }
    }

    var preferredDragRig: DragRig? { hitPriorityRigs.first }

    var defaultAnimationSequence: (intro: LobbyClip, idle: LobbyClip)? {
        let idleClips = clips.values.filter { $0.isTrackMainIdle && $0.loop != 0 }
        for intro in clips.values where intro.loop == 0 && intro.finishMode == "PlayIdle" {
            guard let target = intro.nextClipObject?.split(separator: "-").last.map(String.init),
                  let idle = idleClips.first(where: { $0.clipName == target }) else { continue }
            return (intro, idle)
        }
        return nil
    }

    var defaultAnimationName: String? {
        defaultAnimationSequence?.intro.clipName
            ?? clips.values.first(where: { $0.isTrackMainIdle && $0.loop != 0 })?.clipName
    }

    var idleAnimationName: String? {
        defaultAnimationSequence?.idle.clipName
            ?? clips.values.first(where: { $0.isTrackMainIdle && $0.loop != 0 })?.clipName
    }

    func details(directoryName: String, fileNames: [String]) -> InteractionProfileDetails {
        InteractionProfileDetails(
            directoryName: directoryName,
            fileNames: fileNames,
            rigCount: dragRigs.count,
            rigs: dragRigs.map { rig in
                InteractionRigDetails(
                    objectName: rig.gameObject,
                    boneName: rig.bone,
                    colliderWidth: rig.boxCollider.x,
                    colliderHeight: rig.boxCollider.y,
                    colliderScaleFactor: rig.colliderScaleFactor,
                    colliderCenter: rig.boxColliderCenter.map {
                        String(format: "%.1f, %.1f", $0.x, $0.y)
                    },
                    colliderState: rig.boxColliderDetail.map {
                        "\($0.enabled ? "Enabled" : "Disabled") · \($0.isTrigger ? "Trigger" : "Solid")"
                    },
                    gameObjectActive: rig.gameObjectActive,
                    hasColliderTransform: rig.hasExactColliderTransform,
                    gameObjectTransformCount: rig.gameObjectChain?.count ?? 0,
                    widgetSummary: rig.uiWidget.map {
                        String(format: "%.0f × %.0f / %d / %d", $0.width, $0.height, $0.pivot, $0.depth)
                    },
                    pressClip: clip(for: rig.ingClipRef)?.clipName,
                    releaseClip: clip(for: rig.endClipRef)?.clipName
                )
            },
            clipCount: clips.count
        )
    }
}

private enum TransformPath {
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

    static func skeletonRootScale(
        from source: [LobbyInteractionProfile.TransformRecord],
        to destination: [LobbyInteractionProfile.TransformRecord]
    ) -> Double? {
        let commonCount = zip(source.reversed(), destination.reversed())
            .prefix { $0.pathID == $1.pathID }
            .count
        let destinationExclusiveCount = destination.count - commonCount
        guard destinationExclusiveCount > 0 else { return nil }
        let root = destination[destinationExclusiveCount - 1].localScale
        return (abs(root.x) + abs(root.y)) / 2
    }
}

private extension LobbyInteractionProfile.TransformRecord {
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

// swiftlint:enable nesting
