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

    struct SceneLayout {
        var skeletonRootName: String
        var mostWideScale: Double
        var mostNarrowScale: Double

        /// Used when a sample has no exported background record. Nearly all exported records share these values,
        /// and an empty root name makes the lookup fall back to the `_home` bone.
        static let exportedDefault = SceneLayout(skeletonRootName: "", mostWideScale: 1, mostNarrowScale: 1.15)

        /// Mirrors the game's UIManualScaleByAspect interpolation around the standard aspect.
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

        /// An explicit mix, or nil for the default. A mix of 0 is treated as unset so poses blend instead of snapping.
        func transitionMixDuration(from outgoing: LobbyClip?) -> Float? {
            if !useDefaultIntroMix, introMix > 0 { return Float(introMix) }
            if let outgoing, !outgoing.useDefaultOutroMix, outgoing.outroMix > 0 { return Float(outgoing.outroMix) }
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
            } else if let background = (try? decoder.decode([LobbyBackground].self, from: data))?.first {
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

    private static let referenceCameraHeight: CGFloat = 1440

    /// Finds the skeleton root transform by its exported name. A few rigs export a background name that
    /// differs from the bone name, so fall back to the bone chain's `_home` root.
    private func skeletonRootTransform(named name: String) -> TransformRecord? {
        let exact = dragRigs.lazy
            .flatMap { ($0.boneChain ?? []) + ($0.gameObjectChain ?? []) }
            .first { $0.name == name }
        return exact ?? dragRigs.lazy.compactMap { $0.skeletonRootTransformPath?.first }.first
    }

    /// Camera rectangle in skeleton space, rebuilt from exported scene data only.
    /// The skeleton root sits at its exported local position, so the camera centers on the canvas origin
    /// relative to it.
    /// The root transform exists only in the bone chain, never in the game-object chain.
    func sceneCameraBounds(viewportSize: CGSize) -> CGRect? {
        let sceneLayout = sceneLayout ?? .exportedDefault
        guard let transform = skeletonRootTransform(named: sceneLayout.skeletonRootName)
        else { return nil }

        let aspect = max(0.01, viewportSize.width / max(1, viewportSize.height))
        let aspectScale = sceneLayout.aspectScale(for: aspect)
        // The game camera is defined in scene units, so the framing must not depend on window size.
        let cameraHeight = Self.referenceCameraHeight / aspectScale
        let cameraWidth = cameraHeight * aspect
        // The camera bounds use a downward Y axis, so the vertical sign is opposite to the horizontal one.
        let center = CGPoint(
            x: CGFloat(-transform.localPosition.x),
            y: CGFloat(transform.localPosition.y)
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
            let lhsDepth = $0.uiWidget?.depth ?? 0
            let rhsDepth = $1.uiWidget?.depth ?? 0
            if lhsDepth != rhsDepth { return lhsDepth > rhsDepth }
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

// swiftlint:enable nesting
