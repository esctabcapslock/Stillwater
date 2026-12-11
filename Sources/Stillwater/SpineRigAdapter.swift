import AppKit
import Metal
import StillwaterSpineMetal

/// Blend time for clips that do not set their own, matching the 0.2s default of the original runtime.
private let profileDefaultMix: Float = 0.2

/// Builds the interactive character view for one runtime version. All behavior lives here; the version only
/// decides how a character is loaded (see ``SpineSceneBackend``).
@MainActor
// swiftlint:disable:next type_body_length
struct SpineRigAdapter<Backend: SpineSceneBackend>: SpineRuntimeAdapter {
    var runtimeVersion: String { Backend.runtimeVersion }

    func loadAssets(
        atlasURL: URL,
        skeletonURL: URL,
        lobbyProfile: LobbyInteractionProfile?,
        backgroundAtlasURL: URL?
    ) async throws -> SpineRuntimeAssets {
        let character = try await Backend.loadAsset(atlasURL: atlasURL, skeletonURL: skeletonURL)
        var background: (any SpineRigAsset)?
        if let files = lobbyProfile?.backgroundFiles(besides: skeletonURL) {
            background = try await Backend.loadAsset(
                atlasURL: backgroundAtlasURL ?? files.atlas,
                skeletonURL: files.skeleton
            )
        }
        return SpineRuntimeAssets(character: character, background: background)
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity function_parameter_count
    func makeView(
        assets: SpineRuntimeAssets,
        skeletonURL _: URL,
        placement: SpinePlacement,
        viewportSize: CGSize,
        animation: String,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool,
        lobbyProfile: LobbyInteractionProfile?
    ) throws -> SpineRuntimeView {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw NSError(domain: "Stillwater.SpineRenderer", code: 1)
        }
        let scene = assets.character.makeScene()
        let metadata = SpineAnimationMetadata(
            animations: scene.animations,
            // A profile without any exact collider still names its first rig's bone as the drag target.
            interactionTargetBone: (lobbyProfile?.preferredDragRig ?? lobbyProfile?.dragRigs.first)?.bone,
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
        var pointerPosition: CGPoint?
        var pointerIsPressed = false
        let talk = LobbyTalkSequencer()
        var isFollowingTouch = false
        var didLogTouchProbe = false
        var onTouchProbe: ((SpineTouchHit) -> Void)?
        var onProfileProbe: ((Bool, String, [SpineColliderDebugShape]) -> Void)?
        var onRigTargetProbe: ((CGPoint?, String) -> Void)?
        let interactionTargetName = metadata.interactionTargetBone
        let requestedAnimation = animation.isEmpty
            ? lobbyProfile?.defaultAnimationName ?? petInteraction.idleAnimation
            : animation
        var controllerIsInitialized = false
        let firstFrame = FirstFrameSignal()

        let cameraBounds = lobbyProfile?.sceneCameraBounds(viewportSize: viewportSize)
            ?? Self.idlePoseCameraBounds(of: scene, animation: requestedAnimation, viewportSize: viewportSize)
        scene.visibleRegion = cameraBounds
        scene.on(.prepare) { scene in
            controllerIsInitialized = true
            scene.defaultMix = lobbyProfile == nil ? 0.25 : profileDefaultMix
            guard let selectedAnimation = scene.animation(named: requestedAnimation)?.name
                ?? scene.animations.first?.name
            else { return }
            let petAnimation = petInteraction.petAnimation.flatMap { scene.animation(named: $0)?.name }
                ?? selectedAnimation
            if lobbyProfile == nil {
                scene.setMix(from: selectedAnimation, to: petAnimation, duration: 0.25)
                scene.setMix(from: petAnimation, to: selectedAnimation, duration: 0.25)
            }
            if !Self.playDefaultProfileSequence(
                profile: lobbyProfile,
                requestedAnimation: requestedAnimation,
                scene: scene
            ) {
                scene.play(selectedAnimation, track: 0, loop: true)
            }
        }
        scene.on(.posed) { scene in
            let now = ProcessInfo.processInfo.systemUptime
            let frameDelta = min(0.1, max(0, now - lastProfileUpdateTime))
            lastProfileUpdateTime = now
            if let rig = activeRig, let bone = scene.bone(named: rig.bone) {
                let rest = CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                let local = profileDragPressed
                    ? profilePointerPosition.map {
                        SpineDragRigFollow.targetLocal(
                            pointer: $0,
                            dragOrigin: profileDragStartPosition,
                            rig: rig,
                            toParentLocal: bone.parentLocalConverter()
                        )
                    } ?? rest
                    : rest
                let current = bone.localPosition
                let followSpeed = profileDragPressed ? rig.followDragSpeed01 : rig.followReleaseSpeed01
                let fraction = min(1, max(0, followSpeed * frameDelta * 60))
                bone.localPosition = CGPoint(
                    x: current.x + (local.x - current.x) * fraction,
                    y: current.y + (local.y - current.y) * fraction
                )
            }
            for (pathID, rig) in Array(returningRigs) {
                guard let bone = scene.bone(named: rig.bone) else {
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
        scene.on(.settled) { scene in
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
                        play: { Self.playProfileClip($0, profile: profile, scene: scene) },
                        duration: { name in scene.animation(named: name)?.duration ?? 0 }
                    )
                    if pointerIsPressed, activeRig == nil, pointerDownAt == nil, let hitRig {
                        selectedRig = hitRig
                        pointerDownAt = Date()
                        profileDragStartPosition = pointerPosition
                    }
                    let triggerReady = pointerDownAt.flatMap { pendingAt in
                        selectedRig.map { Date().timeIntervalSince(pendingAt) >= $0.triggerDelay }
                    } ?? false
                    if pointerIsPressed, triggerReady, let rig = selectedRig {
                        for returningRig in returningRigs.values {
                            scene.bone(named: returningRig.bone)?.localPosition = CGPoint(
                                x: returningRig.origLocalPos.x * 100,
                                y: returningRig.origLocalPos.y * 100
                            )
                        }
                        returningRigs.removeAll()
                        activeRig = rig
                        pointerDownAt = nil
                        if let clip = profile.clip(for: rig.ingClipRef) {
                            Self.playProfileClip(clip, profile: profile, scene: scene)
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
                            Self.playProfileClip(clip, profile: profile, scene: scene)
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
                    guard let bone = scene.bone(named: candidate.bone) else { return nil }
                    return SpineHeadHitTesting.viewPoint(fromSkeletonPoint: bone.worldPosition, controller: scene)
                }
                let targetDetail = rig.map { "\($0.bone) · following" }
                    ?? targetRig.map { "\($0.bone) · profile target" }
                    ?? ""
                onRigTargetProbe?(target, targetDetail)
                let hit = activeRig != nil || pointerDownAt != nil || hitRig != nil
                let rigState = pointerIsPressed ? "Selected" : "Hover"
                let rigName = rig.map { "\($0.gameObject) · \($0.bone)" } ?? "none"
                let overlays = SpineHeadHitTesting.colliderOverlays(
                    profile: profile,
                    selectedRigID: activeRig?.pathID ?? selectedRig?.pathID ?? hitRig?.pathID,
                    controller: scene
                )
                let probe = talk.debugState(
                    hit: hit,
                    label: "\(rigState) · \(rigName)" + Self.motionSummary(scene),
                    state: rigState,
                    overlays: overlays
                )
                onProfileProbe?(probe.hit, probe.label, probe.overlays)
                return
            }
            guard let pointerPosition else { return }
            let hit = SpineHeadHitTesting.hit(pointerPosition, candidates: scene.hitBoxes(testing: pointerPosition))
            onTouchProbe?(hit)
            isFollowingTouch = pointerIsPressed && (isFollowingTouch || hit.isHit)
            if isFollowingTouch {
                onRigTargetProbe?(
                    SpineHeadHitTesting.viewPoint(fromSkeletonPoint: pointerPosition, controller: scene),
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
        }
        scene.on(.presented) { _ in firstFrame.markDrawn() }

        let view = try SpineRenderingSettings.makeView(controller: scene)
        let background = try assets.background.map { try SpineBackgroundLayer.make(asset: $0, camera: cameraBounds) }
        let host = SpineInteractionHostView(
            content: view,
            placement: placement,
            showsPointerMarker: showsPointerMarker,
            debugOverlayEnabled: debugOverlayEnabled,
            cameraBounds: cameraBounds,
            background: background
        )
        host.firstFrame = firstFrame
        // The frame handlers live in the scene, so these closures must not hold the host or the scene strongly:
        // that would make a cycle (scene, handlers, probe, scene) and keep every page texture alive after the
        // window closes.
        onTouchProbe = { [weak host, weak scene] hit in
            guard let host, let scene else { return }
            let area = hit.radius > 0 ? "circle r\(Int(hit.radius))" : "Spine bounding box"
            host.updateTouchResult(
                hit: hit.isHit,
                detail: "\(hit.targetName) · \(area) · \(petInteraction.petAnimation ?? "no pet clip")",
                outline: hit.outline.map {
                    SpineHeadHitTesting.viewPoint(fromSkeletonPoint: $0, controller: scene)
                }
            )
        }
        onRigTargetProbe = { [weak host] point, detail in
            host?.updateRigTargetMarker(at: point, detail: detail)
        }
        onProfileProbe = { [weak host] hit, detail, overlays in
            host?.updateTouchResult(hit: hit, detail: detail, outline: [])
            host?.updateColliderOverlays(overlays)
        }
        host.playback = SpinePlaybackAccess(
            position: { [weak scene] in
                guard controllerIsInitialized, let scene,
                      let entry = scene.current(track: 0)
                else { return nil }
                let duration = Double(entry.animationEnd - entry.animationStart)
                guard duration > 0 else { return nil }
                let time = Double(entry.trackTime)
                return (entry.loop ? time.truncatingRemainder(dividingBy: duration) : min(time, duration), duration)
            },
            seek: { [weak scene] time in
                guard controllerIsInitialized, let scene else { return }
                scene.current(track: 0)?.trackTime = Float(time)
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
                pointerPosition = point.map { scene.skeletonPoint(fromView: $0) }
                profilePointerPosition = pointerPosition
                if point == nil {
                    pointerDownAt = nil
                    profileDragStartPosition = nil
                    if activeRig == nil { selectedRig = nil }
                }
                return
            }
            pointerIsPressed = isPressed
            pointerPosition = point.map { scene.skeletonPoint(fromView: $0) }
            if point == nil || !isPressed {
                isFollowingTouch = false
                onRigTargetProbe?(nil, "")
                didLogTouchProbe = false
            }
        }
        return SpineRuntimeView(view: host, metadata: metadata)
    }

    /// With no exported scene data, the camera frames the first frame of the animation. The skeleton is then
    /// returned to its setup pose with nothing playing, so the first real frame starts from a clean state.
    private static func idlePoseCameraBounds(
        of scene: any SpineRigScene,
        animation: String,
        viewportSize: CGSize
    ) -> CGRect {
        if scene.play(animation, track: 0, loop: true) != nil {
            scene.poseWorldTransforms()
        }
        let skeletonBounds = scene.skeletonBounds
        scene.clearTracks()
        scene.resetToSetupPose()
        return SpineViewport(size: viewportSize).centeredBounds(
            minX: skeletonBounds.minX,
            minY: skeletonBounds.minY,
            width: skeletonBounds.width,
            height: skeletonBounds.height
        )
    }

    /// Every track on every frame, e.g. " · T0 Idle_01 · T1 - · T2 Pat_01_A", so empty tracks show too.
    private static func motionSummary(_ scene: any SpineRigScene) -> String {
        let names = (0 ..< 5).map { track in
            "T\(track) " + (scene.current(track: track)?.animationName ?? "-")
        }
        return " · " + names.joined(separator: " · ")
    }

    /// The clip playing on the track, looked up by the name of its animation.
    private static func currentClip(
        on track: Int,
        profile: LobbyInteractionProfile,
        scene: any SpineRigScene
    ) -> LobbyInteractionProfile.LobbyClip? {
        scene.current(track: track)?.animationName.flatMap { name in
            profile.clips.values.first(where: { $0.clipName == name })
        }
    }

    private static func playProfileClip(
        _ clip: LobbyInteractionProfile.LobbyClip,
        profile: LobbyInteractionProfile,
        scene: any SpineRigScene
    ) {
        guard scene.animation(named: clip.clipName) != nil else { return }
        let outgoingClip = currentClip(on: clip.track, profile: profile, scene: scene)
        let entry = scene.play(clip.clipName, track: clip.track, loop: clip.loop != 0)
        if let mixDuration = clip.transitionMixDuration(from: outgoingClip) {
            entry?.mixDuration = mixDuration
        }
        releaseTrackWhenFinished(clip, scene: scene)
        for syncedName in clip.syncPlayClipObjects {
            let name = syncedName.split(separator: "-").last.map(String.init) ?? syncedName
            guard let synced = profile.clips.values.first(where: { $0.clipName == name }),
                  scene.animation(named: synced.clipName) != nil
            else { continue }
            let outgoingSyncedClip = currentClip(on: synced.track, profile: profile, scene: scene)
            let syncedEntry = scene.play(synced.clipName, track: synced.track, loop: synced.loop != 0)
            if let mixDuration = synced.transitionMixDuration(from: outgoingSyncedClip) {
                syncedEntry?.mixDuration = mixDuration
            }
            releaseTrackWhenFinished(synced, scene: scene)
        }
        guard clip.finishMode == "PlayNext",
              let nextName = clip.nextClipObject?.split(separator: "-").last.map(String.init),
              let nextClip = profile.clips.values.first(where: { $0.clipName == nextName }),
              scene.animation(named: nextClip.clipName) != nil else { return }
        let nextEntry = scene.enqueue(nextClip.clipName, track: nextClip.track, loop: nextClip.loop != 0)
        if let mixDuration = nextClip.transitionMixDuration(from: clip) {
            nextEntry?.mixDuration = mixDuration
        }
        releaseTrackWhenFinished(nextClip, scene: scene)
    }

    /// A one-shot clip on an overlay track must not keep its last pose once it ends, or it would hide the
    /// next clip on a lower track (a finished `PatEnd_01_A` would otherwise keep the eyes open on the next pat).
    private static func releaseTrackWhenFinished(
        _ clip: LobbyInteractionProfile.LobbyClip,
        scene: any SpineRigScene
    ) {
        guard clip.track != 0, clip.loop == 0, clip.finishMode != "PlayNext" else { return }
        scene.enqueueRelease(track: clip.track, mixDuration: profileDefaultMix)
    }

    private static func playDefaultProfileSequence(
        profile: LobbyInteractionProfile?,
        requestedAnimation: String,
        scene: any SpineRigScene
    ) -> Bool {
        guard let sequence = profile?.defaultAnimationSequence,
              requestedAnimation == sequence.intro.clipName,
              scene.animation(named: sequence.intro.clipName) != nil,
              scene.animation(named: sequence.idle.clipName) != nil
        else {
            return false
        }
        let introEntry = scene.play(sequence.intro.clipName, track: sequence.intro.track, loop: false)
        if let mixDuration = sequence.intro.transitionMixDuration(from: nil) {
            introEntry?.mixDuration = mixDuration
        }
        let idleEntry = scene.enqueue(sequence.idle.clipName, track: sequence.idle.track, loop: true)
        if let mixDuration = sequence.idle.transitionMixDuration(from: sequence.intro) {
            idleEntry?.mixDuration = mixDuration
        }
        return true
    }
}
