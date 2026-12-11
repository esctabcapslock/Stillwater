import Foundation

/// Turns the exported Unity lobby data into an interaction file. The game-specific rules (which clip follows
/// which, eye rigs following the pointer, the order of overlapping colliders) end here: the result carries them
/// as explicit values.
extension LobbyInteractionProfile {
    func converted() -> StillwaterInteraction {
        var result = StillwaterInteraction()
        result.scene = convertedScene()
        result.defaultAnimation = defaultAnimationName
        result.targetBone = (preferredDragRig ?? dragRigs.first)?.bone
        result.start = convertedStart()
        var usedIDs = Set<String>()
        func uniqueID(_ name: String) -> String {
            var candidate = name
            var number = 2
            while !usedIDs.insert(candidate).inserted {
                candidate = "\(name)-\(number)"
                number += 1
            }
            return candidate
        }
        result.interactions = hitPriorityRigs.compactMap { convertedDrag($0, id: uniqueID($0.gameObject)) }
        let root = hitPriorityRigs.first?.skeletonRootTransformPath ?? []
        let lines = convertedTalkLines()
        result.interactions += bodyTouches.compactMap { touch in
            let corners = touch.colliderCornersInSkeletonLocal(using: root)
            guard corners.count == 4 else { return nil }
            var events: [InteractionEvent] = []
            if !lines.isEmpty {
                let cycle = CycleAction(items: lines, group: "talk")
                let action = InteractionAction(kind: .cycle(cycle), lock: true)
                events.append(InteractionEvent(type: .press, action: action))
            }
            return Interaction(
                id: uniqueID(touch.gameObject),
                area: InteractionArea(polygon: corners.map(Self.point), depth: touch.uiWidget.depth),
                events: events
            )
        }
        return result
    }

    private static func point(_ point: CGPoint) -> InteractionPoint {
        InteractionPoint(x: Double(point.x), y: Double(point.y))
    }

    private func convertedScene() -> InteractionScene {
        let layout = sceneLayout ?? .exportedDefault
        let camera = skeletonRootTransform(named: layout.skeletonRootName).map {
            InteractionScene.Camera(
                centerX: -$0.localPosition.x, centerY: $0.localPosition.y, height: Double(Self.referenceCameraHeight)
            )
        }
        return InteractionScene(
            camera: camera,
            aspectScale: .init(wide: layout.mostWideScale, narrow: layout.mostNarrowScale),
            background: layout.skeletonRootName.isEmpty ? nil : layout.skeletonRootName
        )
    }

    private func convertedStart() -> [InteractionAction] {
        guard let sequence = defaultAnimationSequence else { return [] }
        var intro = PlayAction(clip: sequence.intro.clipName, track: sequence.intro.track)
        intro.mix = Self.explicitMix(sequence.intro)
        intro.outroMix = Self.explicitOutroMix(sequence.intro)
        var idle = PlayAction(clip: sequence.idle.clipName, track: sequence.idle.track, loop: true)
        idle.mix = Self.explicitMix(sequence.idle)
        idle.outroMix = Self.explicitOutroMix(sequence.idle)
        intro.queue = [idle]
        return [InteractionAction(kind: .play(intro))]
    }

    private func convertedTalkLines() -> [ActionList] {
        talkLines.map { ActionList([InteractionAction(kind: .play(playAction(for: $0.lead)))]) }
    }

    private func convertedDrag(_ rig: DragRig, id: String) -> Interaction? {
        let corners = rig.colliderCornersInSkeletonLocal()
        guard corners.count == 4 else { return nil }
        var follow = FollowAction(bone: rig.bone)
        // An eye follows the pointer itself; everything else follows how far the pointer travelled.
        follow.mode = rig.gameObject.lowercased().contains("eye") ? .absolute : .relative
        follow.min = InteractionPoint(x: rig.minLocalPos.x, y: rig.minLocalPos.y)
        follow.max = InteractionPoint(x: rig.maxLocalPos.x, y: rig.maxLocalPos.y)
        follow.speed = rig.followDragSpeed01
        follow.returnSpeed = rig.followReleaseSpeed01
        follow.origin = InteractionPoint(x: rig.origLocalPos.x, y: rig.origLocalPos.y)
        follow.centerOffset = InteractionPoint(x: rig.boneCenterOffset.x, y: rig.boneCenterOffset.y)
        var events: [InteractionEvent] = []
        if let press = clip(for: rig.ingClipRef) {
            let action = InteractionAction(kind: .play(playAction(for: press)))
            events.append(InteractionEvent(type: .press, action: action))
        }
        events.append(InteractionEvent(type: .drag, action: InteractionAction(kind: .follow(follow))))
        if let release = clip(for: rig.endClipRef) {
            events.append(InteractionEvent(
                type: .release, action: InteractionAction(kind: .play(playAction(for: release)))
            ))
        }
        return Interaction(
            id: id,
            area: InteractionArea(polygon: corners.map(Self.point), depth: rig.uiWidget?.depth ?? 0),
            holdDelay: rig.triggerDelay,
            events: events
        )
    }

    // MARK: - Clips

    private static func explicitMix(_ clip: LobbyClip) -> Double? {
        !clip.useDefaultIntroMix && clip.introMix > 0 ? clip.introMix : nil
    }

    private static func explicitOutroMix(_ clip: LobbyClip) -> Double? {
        !clip.useDefaultOutroMix && clip.outroMix > 0 ? clip.outroMix : nil
    }

    private func clip(named reference: String) -> LobbyClip? {
        let name = reference.split(separator: "-").last.map(String.init) ?? reference
        return clips.values.first { $0.clipName == name }
    }

    /// A one-shot clip on an overlay track must not keep its last pose once it ends, unless it hands over to
    /// the next clip.
    private static func releasesTrack(_ clip: LobbyClip) -> Bool {
        clip.track != 0 && clip.loop == 0 && clip.finishMode != "PlayNext"
    }

    private func playAction(for clip: LobbyClip, followingLinks: Bool = true) -> PlayAction {
        var action = PlayAction(clip: clip.clipName, track: clip.track, loop: clip.loop != 0)
        action.mix = Self.explicitMix(clip)
        action.outroMix = Self.explicitOutroMix(clip)
        action.releaseAfter = Self.releasesTrack(clip)
        guard followingLinks else { return action }
        action.alongside = clip.syncPlayClipObjects.compactMap { name in
            self.clip(named: name).map { playAction(for: $0, followingLinks: false) }
        }
        if clip.finishMode == "PlayNext", let next = clip.nextClipObject.flatMap(self.clip(named:)) {
            action.queue = [playAction(for: next, followingLinks: false)]
        }
        return action
    }
}

extension LobbyInteractionProfile {
    /// Talk lines in order (`Talk_01_*`, `Talk_02_*`, ...). Each line starts from its lead clip, which plays the
    /// synced body clip alongside the mouth clip.
    var talkLines: [(lead: LobbyClip, clipNames: [String])] {
        var groups: [Int: [LobbyClip]] = [:]
        for clip in clips.values {
            let parts = clip.clipName.split(separator: "_")
            guard parts.count == 3, parts[0] == "Talk", let number = Int(parts[1]) else { continue }
            groups[number, default: []].append(clip)
        }
        return groups.keys.sorted().compactMap { number in
            guard let group = groups[number] else { return nil }
            let lead = group.first { !$0.syncPlayClipObjects.isEmpty } ?? group[0]
            return (lead, group.map(\.clipName))
        }
    }
}
