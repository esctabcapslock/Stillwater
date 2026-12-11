import AppKit
import Metal
import StillwaterSpine43

@MainActor
// swiftlint:disable:next type_body_length
struct Spine43RuntimeAdapter: SpineRuntimeAdapter {
    let runtimeVersion = "4.3"

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    func makeView(
        atlasURL: URL,
        skeletonURL: URL,
        placement: SpinePlacement,
        viewportSize: CGSize,
        animation: String = "",
        showsPointerMarker: Bool = false,
        debugOverlayEnabled: Bool = false,
        lobbyProfile: LobbyInteractionProfile? = nil,
        backgroundAtlasURL: URL? = nil
    ) async throws -> SpineRuntimeView {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw NSError(domain: "Stillwater.SpineRenderer", code: 1)
        }
        let asset = try await SpineAsset.load(atlasURL: atlasURL, skeletonURL: skeletonURL, blendSpace: .linear)
        let instance = SpineInstance(asset: asset)
        let interactionTargetName = lobbyProfile?.dragRigs.first?.bone
        let metadata = SpineAnimationMetadata(
            animations: asset.animations.map { SpineAnimationInfo(name: $0.name, duration: Double($0.duration)) },
            interactionTargetBone: lobbyProfile?.preferredDragRig?.bone ?? interactionTargetName,
            defaultAnimation: lobbyProfile?.defaultAnimationName
        )
        let petInteraction = SpinePetInteraction(animations: metadata.animations, selectedAnimation: animation)
        var selectedRig: LobbyInteractionProfile.DragRig?
        var pointerDownAt: Date?
        var activeRig: LobbyInteractionProfile.DragRig?
        var returningRigs: [Int64: LobbyInteractionProfile.DragRig] = [:]
        var profileDragPressed = false
        var profilePointerPosition: CGPoint?
        var profileDragStartPosition: CGPoint?
        var releasePending = false
        var lastProfileUpdateTime = ProcessInfo.processInfo.systemUptime
        let hitTester = SpineHitTester()
        var pointerPosition: CGPoint?
        var pointerIsPressed = false
        var petting = false
        let talk = LobbyTalkSequencer()
        var isFollowingTouch = false
        var didLogTouchProbe = false
        var onTouchProbe: ((SpineTouchHit) -> Void)?
        var onProfileProbe: ((Bool, String, [SpineColliderDebugShape]) -> Void)?
        var onRigTargetProbe: ((CGPoint?, String) -> Void)?
        let requestedAnimation = animation.isEmpty
            ? lobbyProfile?.defaultAnimationName ?? petInteraction.idleAnimation
            : animation
        var controllerIsInitialized = false
        let firstFrame = FirstFrameSignal()

        let cameraBounds: CGRect
        if let sceneBounds = lobbyProfile?.sceneCameraBounds(viewportSize: viewportSize) {
            cameraBounds = sceneBounds
        } else {
            // No exported scene data: frame the idle pose bounds as a fallback.
            if let idle = asset.animation(named: requestedAnimation) {
                instance.playback.play(idle, track: 0, loop: true)
                instance.step(by: 0)
            }
            let skeletonBounds = instance.skeleton.bounds
            instance.playback.stopAll()
            cameraBounds = SpineViewport(size: viewportSize).centeredBounds(
                minX: skeletonBounds.minX,
                minY: skeletonBounds.minY,
                width: skeletonBounds.width,
                height: skeletonBounds.height
            )
        }

        let controller = SpineSceneController(instance: instance, visibleRegion: cameraBounds)
        controller.on(.prepare) { controller in
            controllerIsInitialized = true
            controller.playback.defaultMix = lobbyProfile == nil ? 0.25 : Self.profileDefaultMix
            guard let selectedAnimation = controller.animation(named: requestedAnimation)
                ?? controller.animations.first
            else { return }
            if lobbyProfile == nil, let pet = petInteraction.petAnimation.flatMap(controller.animation(named:)) {
                controller.playback.setMix(from: selectedAnimation, to: pet, duration: 0.25)
                controller.playback.setMix(from: pet, to: selectedAnimation, duration: 0.25)
            }
            if !Self.playDefaultProfileSequence43(
                profile: lobbyProfile,
                requestedAnimation: requestedAnimation,
                controller: controller
            ) {
                controller.playback.play(selectedAnimation, track: 0, loop: true)
            }
        }
        controller.on(.posed) { controller in
            let now = ProcessInfo.processInfo.systemUptime
            let frameDelta = min(0.1, max(0, now - lastProfileUpdateTime))
            lastProfileUpdateTime = now
            if let rig = activeRig, let bone = controller.skeleton.bone(named: rig.bone) {
                let target = profileDragPressed
                    ? profilePointerPosition.map { pointer in
                        SpineDragRigFollow.targetLocal(
                            pointer: pointer,
                            dragOrigin: profileDragStartPosition,
                            rig: rig,
                            toParentLocal: bone.parent.map { parent in { parent.localPoint(fromWorld: $0) } }
                        )
                    }
                    ?? CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                    : CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                let current = bone.localPosition
                let followSpeed = profileDragPressed ? rig.followDragSpeed01 : rig.followReleaseSpeed01
                let fraction = min(1, max(0, followSpeed * frameDelta * 60))
                bone.localPosition = CGPoint(
                    x: current.x + (target.x - current.x) * fraction,
                    y: current.y + (target.y - current.y) * fraction
                )
            }
            for (pathID, rig) in Array(returningRigs) {
                guard let bone = controller.skeleton.bone(named: rig.bone) else {
                    returningRigs.removeValue(forKey: pathID)
                    continue
                }
                let target = CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                let current = bone.localPosition
                let fraction = min(1, max(0, rig.followReleaseSpeed01 * frameDelta * 60))
                let next = CGPoint(
                    x: current.x + (target.x - current.x) * fraction,
                    y: current.y + (target.y - current.y) * fraction
                )
                bone.localPosition = next
                if hypot(next.x - target.x, next.y - target.y) < 0.01 {
                    returningRigs.removeValue(forKey: pathID)
                }
            }
        }
        controller.on(.settled) { controller in
            if let profile = lobbyProfile {
                var hitRig: LobbyInteractionProfile.DragRig?
                if let pointerPosition {
                    hitRig = profile.hitPriorityRigs.first { candidate in
                        candidate.containsCollider(
                            pointerInSkeletonLocal: pointerPosition
                        )
                    }
                    hitRig = talk.resolve(
                        .init(
                            profile: profile,
                            pointer: pointerPosition,
                            isPressed: pointerIsPressed,
                            hitRig: hitRig,
                            hasRigInProgress: activeRig != nil || selectedRig != nil
                        ),
                        play: { Self.playProfileClip43($0, profile: profile, controller: controller) },
                        duration: { name in controller.animation(named: name).map { Double($0.duration) } ?? 0 }
                    )
                    if pointerIsPressed, activeRig == nil, pointerDownAt == nil, let hitRig {
                        selectedRig = hitRig
                        pointerDownAt = Date()
                        profileDragStartPosition = pointerPosition
                    }
                    let triggerReady = pointerDownAt.flatMap { pressedAt in
                        selectedRig.map { Date().timeIntervalSince(pressedAt) >= $0.triggerDelay }
                    } ?? false
                    if pointerIsPressed, triggerReady, let rig = selectedRig {
                        for returningRig in returningRigs.values {
                            controller.skeleton.bone(named: returningRig.bone)?.localPosition = CGPoint(
                                x: returningRig.origLocalPos.x * 100,
                                y: returningRig.origLocalPos.y * 100
                            )
                        }
                        returningRigs.removeAll()
                        activeRig = rig
                        pointerDownAt = nil
                        if let clip = profile.clip(for: rig.ingClipRef) {
                            Self.playProfileClip43(clip, profile: profile, controller: controller)
                        }
                    }
                } else {
                    pointerDownAt = nil
                    talk.pointerLost()
                    if activeRig == nil { selectedRig = nil }
                    profilePointerPosition = nil
                    profileDragStartPosition = nil
                }
                if releasePending {
                    if let rig = activeRig {
                        if let clip = profile.clip(for: rig.endClipRef) {
                            Self.playProfileClip43(clip, profile: profile, controller: controller)
                        }
                        returningRigs[rig.pathID] = rig
                        activeRig = nil
                        selectedRig = nil
                    }
                    releasePending = false
                }
                let rig = activeRig ?? selectedRig ?? hitRig
                let targetRig = rig ?? (debugOverlayEnabled ? profile.preferredDragRig : nil)
                let target = targetRig.flatMap { candidate -> CGPoint? in
                    guard let bone = controller.skeleton.bone(named: candidate.bone) else { return nil }
                    return SpineHeadHitTesting.viewPoint(fromSkeletonPoint: bone.worldPosition, controller: controller)
                }
                let targetDetail = rig.map { "\($0.bone) · following" }
                    ?? targetRig.map { "\($0.bone) · profile target" }
                    ?? ""
                onRigTargetProbe?(target, targetDetail)
                let rigState = pointerIsPressed ? "Selected" : "Hover"
                let rigName = rig.map { "\($0.gameObject) · \($0.bone)" } ?? "none"
                let overlays = SpineHeadHitTesting.colliderOverlays(
                    profile: profile,
                    selectedRigID: activeRig?.pathID ?? selectedRig?.pathID ?? hitRig?.pathID,
                    controller: controller
                )
                let probe = talk.debugState(
                    hit: activeRig != nil || pointerDownAt != nil || hitRig != nil,
                    label: "\(rigState) · \(rigName)" + Self.motionSummary43(controller),
                    state: rigState,
                    overlays: overlays
                )
                onProfileProbe?(probe.hit, probe.label, probe.overlays)
                return
            }
            guard let pointerPosition else { return }
            let hit = SpineHeadHitTesting.hit(
                pointerPosition,
                candidates: hitTester.boxes(in: controller.instance, testing: pointerPosition).map {
                    SpineTouchCandidate(name: $0.name, outline: $0.outline, containsPoint: $0.containsPoint)
                }
            )
            onTouchProbe?(hit)
            isFollowingTouch = pointerIsPressed && (isFollowingTouch || hit.isHit)
            if isFollowingTouch {
                onRigTargetProbe?(
                    SpineHeadHitTesting.viewPoint(fromSkeletonPoint: pointerPosition, controller: controller),
                    interactionTargetName.map { "IK \($0) · tracking" } ?? "IK target missing"
                )
            }
            if !didLogTouchProbe {
                didLogTouchProbe = true
                NSLog(
                    "Spine touch: point=(%.1f, %.1f), target=%@ at (%.1f, %.1f), "
                        + "radius=%.1f, hit=%@, animation=%@, pet=%@",
                    pointerPosition.x,
                    pointerPosition.y,
                    hit.targetName,
                    hit.anchor.x,
                    hit.anchor.y,
                    hit.radius,
                    String(hit.isHit),
                    requestedAnimation,
                    petInteraction.petAnimation ?? "<none>"
                )
            }
            let shouldPet = lobbyProfile != nil && pointerIsPressed && hit.isHit && petInteraction.petAnimation != nil
            if shouldPet {
                guard !petting else { return }
                petting = true
                guard let petAnimation = petInteraction.petAnimation,
                      let pet = controller.animation(named: petAnimation)
                else { return }
                NSLog("Spine pet started: %@", petAnimation)
                let outgoingName = controller.playback.current(track: 0)?.animationName
                let outgoingClip = outgoingName.flatMap { name in
                    lobbyProfile?.clips.values.first(where: { $0.clipName == name })
                }
                let incomingClip = lobbyProfile?.clips.values.first(where: { $0.clipName == petAnimation })
                let petEntry = controller.playback.play(pet, track: 0, loop: true)
                if let incomingClip, let mixDuration = incomingClip.transitionMixDuration(from: outgoingClip) {
                    petEntry.mixDuration = mixDuration
                } else if lobbyProfile == nil {
                    petEntry.mixDuration = 0.25
                }
            }
        }
        controller.on(.presented) { _ in firstFrame.markDrawn() }

        let view = try SpineRenderingSettings.makeView(controller: controller)
        var background: NSView?
        if let files = lobbyProfile?.backgroundFiles(besides: skeletonURL) {
            background = try await SpineBackgroundLayer.make43(
                files: (files.skeleton, backgroundAtlasURL ?? files.atlas),
                camera: cameraBounds
            )
        }
        let host = SpineInteractionHostView(
            content: view,
            placement: placement,
            showsPointerMarker: showsPointerMarker,
            debugOverlayEnabled: debugOverlayEnabled,
            cameraBounds: cameraBounds,
            background: background
        )
        host.firstFrame = firstFrame
        onTouchProbe = { hit in
            let area = hit.radius > 0 ? "circle r\(Int(hit.radius))" : "Spine bounding box"
            host.updateTouchResult(
                hit: hit.isHit,
                detail: "\(hit.targetName) · \(area) · \(petInteraction.petAnimation ?? "no pet clip")",
                outline: hit.outline.map {
                    SpineHeadHitTesting.viewPoint(fromSkeletonPoint: $0, controller: controller)
                }
            )
        }
        onProfileProbe = { hit, detail, overlays in
            host.updateTouchResult(hit: hit, detail: detail, outline: [])
            host.updateColliderOverlays(overlays)
        }
        onRigTargetProbe = { point, detail in
            host.updateRigTargetMarker(at: point, detail: detail)
        }
        host.playback = SpinePlaybackAccess(
            position: { [weak controller] in
                guard controllerIsInitialized, let controller,
                      let entry = controller.playback.current(track: 0)
                else { return nil }
                let duration = Double(entry.animationEnd - entry.animationStart)
                guard duration > 0 else { return nil }
                let time = Double(entry.trackTime)
                return (entry.loop ? time.truncatingRemainder(dividingBy: duration) : min(time, duration), duration)
            },
            seek: { [weak controller] time in
                guard controllerIsInitialized, let controller else { return }
                controller.playback.current(track: 0)?.trackTime = Float(time)
            }
        )
        host.onPointerMove = { (point: CGPoint?, isPressed: Bool) in
            guard controllerIsInitialized else { return }
            if lobbyProfile != nil {
                let wasPressed = pointerIsPressed
                pointerIsPressed = isPressed
                profileDragPressed = isPressed
                if wasPressed, !isPressed {
                    releasePending = true
                    profileDragStartPosition = nil
                    if activeRig == nil {
                        pointerDownAt = nil
                        selectedRig = nil
                    }
                }
                pointerPosition = point.map { controller.skeletonPoint(fromView: $0) }
                profilePointerPosition = pointerPosition
                if point == nil {
                    pointerDownAt = nil
                    profileDragStartPosition = nil
                    if activeRig == nil { selectedRig = nil }
                }
                return
            }
            pointerIsPressed = isPressed
            pointerPosition = point.map { controller.skeletonPoint(fromView: $0) }
            if point == nil || !isPressed {
                isFollowingTouch = false
                onRigTargetProbe?(nil, "")
                let wasPetting = petting
                petting = false
                didLogTouchProbe = false
                guard wasPetting else { return }
                let idle = controller.animation(named: petInteraction.idleAnimation)
                if let end = petInteraction.petEndAnimation.flatMap(controller.animation(named:)) {
                    controller.playback.play(end, track: 0, loop: false)
                    if let idle { controller.playback.enqueue(idle, track: 0, loop: true) }
                } else if let idle {
                    controller.playback.play(idle, track: 0, loop: true)
                }
            }
        }
        return SpineRuntimeView(view: host, metadata: metadata)
    }

    private static func motionSummary43(_ controller: SpineSceneController) -> String {
        let names = (0 ..< 5).map { track in
            "T\(track) " + (controller.playback.current(track: track)?.animationName ?? "-")
        }
        return " · " + names.joined(separator: " · ")
    }

    private static let profileDefaultMix: Float = 0.2

    /// The clip playing on the track, looked up by the name of its animation.
    private static func currentClip(
        on track: Int,
        profile: LobbyInteractionProfile,
        controller: SpineSceneController
    ) -> LobbyInteractionProfile.LobbyClip? {
        controller.playback.current(track: track)?.animationName.flatMap { name in
            profile.clips.values.first(where: { $0.clipName == name })
        }
    }

    private static func playProfileClip43(
        _ clip: LobbyInteractionProfile.LobbyClip,
        profile: LobbyInteractionProfile,
        controller: SpineSceneController
    ) {
        guard let animation = controller.animation(named: clip.clipName) else { return }
        let outgoingClip = currentClip(on: clip.track, profile: profile, controller: controller)
        let entry = controller.playback.play(animation, track: clip.track, loop: clip.loop != 0)
        if let mixDuration = clip.transitionMixDuration(from: outgoingClip) {
            entry.mixDuration = mixDuration
        }
        Self.releaseTrackWhenFinished43(clip, controller: controller)
        for syncedName in clip.syncPlayClipObjects {
            let name = syncedName.split(separator: "-").last.map(String.init) ?? syncedName
            guard let synced = profile.clips.values.first(where: { $0.clipName == name }),
                  let syncedAnimation = controller.animation(named: synced.clipName)
            else { continue }
            let outgoingSyncedClip = currentClip(on: synced.track, profile: profile, controller: controller)
            let syncedEntry = controller.playback.play(syncedAnimation, track: synced.track, loop: synced.loop != 0)
            if let mixDuration = synced.transitionMixDuration(from: outgoingSyncedClip) {
                syncedEntry.mixDuration = mixDuration
            }
            Self.releaseTrackWhenFinished43(synced, controller: controller)
        }
        guard clip.finishMode == "PlayNext",
              let nextName = clip.nextClipObject?.split(separator: "-").last.map(String.init),
              let nextClip = profile.clips.values.first(where: { $0.clipName == nextName }),
              let nextAnimation = controller.animation(named: nextClip.clipName) else { return }
        let nextEntry = controller.playback.enqueue(nextAnimation, track: nextClip.track, loop: nextClip.loop != 0)
        if let mixDuration = nextClip.transitionMixDuration(from: clip) {
            nextEntry.mixDuration = mixDuration
        }
        releaseTrackWhenFinished43(nextClip, controller: controller)
    }

    /// See `Spine42RuntimeAdapter`: a finished one-shot overlay clip must not keep its last pose.
    private static func releaseTrackWhenFinished43(
        _ clip: LobbyInteractionProfile.LobbyClip,
        controller: SpineSceneController
    ) {
        guard clip.track != 0, clip.loop == 0, clip.finishMode != "PlayNext" else { return }
        controller.playback.enqueueRelease(track: clip.track, mixDuration: profileDefaultMix)
    }

    private static func playDefaultProfileSequence43(
        profile: LobbyInteractionProfile?,
        requestedAnimation: String,
        controller: SpineSceneController
    ) -> Bool {
        guard let sequence = profile?.defaultAnimationSequence,
              requestedAnimation == sequence.intro.clipName,
              let intro = controller.animation(named: sequence.intro.clipName),
              let idle = controller.animation(named: sequence.idle.clipName)
        else { return false }
        let introEntry = controller.playback.play(intro, track: sequence.intro.track, loop: false)
        if let mixDuration = sequence.intro.transitionMixDuration(from: nil) {
            introEntry.mixDuration = mixDuration
        }
        let idleEntry = controller.playback.enqueue(idle, track: sequence.idle.track, loop: true)
        if let mixDuration = sequence.idle.transitionMixDuration(from: sequence.intro) {
            idleEntry.mixDuration = mixDuration
        }
        return true
    }
}
