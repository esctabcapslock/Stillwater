import AppKit
import Metal
import MetalKit
import Spine
import SpineiOS
import SpineSwift

// swiftlint:disable file_length
@MainActor
protocol SpineRuntimeAdapter {
    var runtimeVersion: String { get }
    // swiftlint:disable:next function_parameter_count
    func makeView(
        atlasURL: URL,
        skeletonURL: URL,
        placement: SpinePlacement,
        viewportSize: CGSize,
        animation: String,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool,
        lobbyProfile: LobbyInteractionProfile?,
        backgroundAtlasURL: URL?
    ) async throws -> SpineRuntimeView
}

extension Spine.SpineUIView: SpineCameraAdjustable {}
extension SpineiOS.SpineUIView: SpineCameraAdjustable {}

/// Spine views whose rendering can be switched; resuming also resets the frame clock so time does not jump.
@MainActor
protocol SpineRenderToggling: AnyObject {
    var isRendering: Bool { get set }
}

extension Spine.SpineUIView: SpineRenderToggling {}
extension SpineiOS.SpineUIView: SpineRenderToggling {}

struct SpineAnimationInfo: Codable, Equatable, Identifiable {
    var name: String
    var duration: Double
    var id: String { name }
}

struct SpineAnimationMetadata {
    var animations: [SpineAnimationInfo]
    var interactionTargetBone: String?
    var defaultAnimation: String?
}

private struct SpinePetInteraction {
    let petAnimation: String?
    let petEndAnimation: String?
    let idleAnimation: String

    init(animations: [SpineAnimationInfo], selectedAnimation: String) {
        let normalized = animations.map { ($0, $0.name.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let petCandidates = normalized.filter { $0.1.contains("pat") && !$0.1.contains("end") }
        let endCandidate = normalized.first { $0.1.contains("patend") && $0.0.duration > 0.05 }
        let animatedPet = petCandidates.first { $0.0.duration > 0.05 }
        let selectedPet = animatedPet ?? endCandidate ?? petCandidates.first
        petAnimation = selectedPet?.0.name
        petEndAnimation = selectedPet?.0.name == endCandidate?.0.name ? nil : endCandidate?.0.name
        idleAnimation = animations.first { $0.name == selectedAnimation }?.name
            ?? normalized.first { $0.1.contains("idle") }?.0.name
            ?? selectedAnimation
    }
}

struct SpineRuntimeView {
    var view: NSView
    var metadata: SpineAnimationMetadata
}

@MainActor
enum SpineRuntimeRegistry {
    static func adapter(for skeletonURL: URL) throws -> any SpineRuntimeAdapter {
        switch try SpineFileDiagnostics.runtimeFamily(at: skeletonURL) {
        case "4.2": Spine42RuntimeAdapter()
        case "4.3": Spine43RuntimeAdapter()
        case let version:
            throw SpineVersionMismatch(
                message: "No Spine runtime is registered for export version \(version ?? "unknown").",
                userFacingMessage: "This Spine export version is not supported."
            )
        }
    }
}

@MainActor
// swiftlint:disable:next type_body_length
private struct Spine42RuntimeAdapter: SpineRuntimeAdapter {
    let runtimeVersion = "4.2"

    // Spine wires the drawable to its controller from the view lifecycle.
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
        let drawable = try await Spine.SkeletonDrawableWrapper.fromFile(
            atlasFile: atlasURL,
            skeletonFile: skeletonURL
        )
        let metadata = SpineAnimationMetadata(
            animations: drawable.skeletonData.animations.compactMap { animation in
                animation.name.map { SpineAnimationInfo(name: $0, duration: Double(animation.duration)) }
            },
            interactionTargetBone: lobbyProfile?.preferredDragRig?.bone,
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
        let touchBounds = Spine.SkeletonBounds.create()
        var pointerPosition: CGPoint?
        var pointerIsPressed = false
        var petting = false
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
        let controller = Spine.SpineController(onInitialized: { controller in
            controllerIsInitialized = true
            controller.animationStateData.defaultMix = lobbyProfile == nil ? 0.25 : Self.profileDefaultMix
            guard !controller.skeletonData.animations.isEmpty else { return }
            let selectedAnimation = controller.skeletonData.animations.first { $0.name == requestedAnimation }
                ?? controller.skeletonData.animations[0]
            let petAnimation = controller.skeletonData.animations.first { $0.name == petInteraction.petAnimation }
                ?? selectedAnimation
            if lobbyProfile == nil {
                controller.animationStateData.setMix(from: selectedAnimation, to: petAnimation, duration: 0.25)
                controller.animationStateData.setMix(from: petAnimation, to: selectedAnimation, duration: 0.25)
            }
            if !Self.playDefaultProfileSequence42(
                profile: lobbyProfile,
                requestedAnimation: requestedAnimation,
                controller: controller
            ) {
                _ = controller.animationState.setAnimation(
                    trackIndex: 0,
                    animation: selectedAnimation,
                    loop: true
                )
            }
        }, onBeforeUpdateWorldTransforms: { controller in
            let now = ProcessInfo.processInfo.systemUptime
            let frameDelta = min(0.1, max(0, now - lastProfileUpdateTime))
            lastProfileUpdateTime = now
            if let rig = activeRig, let bone = controller.skeleton.findBone(boneName: rig.bone) {
                let local = profileDragPressed
                    ? profilePointerPosition.map {
                        Self.profileTargetLocal(
                            pointer: $0,
                            dragOrigin: profileDragStartPosition,
                            rig: rig,
                            bone: bone
                        )
                    }
                    ?? CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                    : CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                let current = CGPoint(x: CGFloat(bone.x), y: CGFloat(bone.y))
                let followSpeed = profileDragPressed ? rig.followDragSpeed01 : rig.followReleaseSpeed01
                let fraction = min(1, max(0, followSpeed * frameDelta * 60))
                let next = CGPoint(
                    x: current.x + (local.x - current.x) * fraction,
                    y: current.y + (local.y - current.y) * fraction
                )
                bone.x = Float(next.x)
                bone.y = Float(next.y)
            }
            for (pathID, rig) in Array(returningRigs) {
                guard let bone = controller.skeleton.findBone(boneName: rig.bone) else {
                    returningRigs.removeValue(forKey: pathID)
                    continue
                }
                let target = CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                let current = CGPoint(x: CGFloat(bone.x), y: CGFloat(bone.y))
                let fraction = min(1, max(0, rig.followReleaseSpeed01 * frameDelta * 60))
                let next = CGPoint(
                    x: current.x + (target.x - current.x) * fraction,
                    y: current.y + (target.y - current.y) * fraction
                )
                bone.x = Float(next.x)
                bone.y = Float(next.y)
                if hypot(next.x - target.x, next.y - target.y) < 0.01 {
                    returningRigs.removeValue(forKey: pathID)
                }
            }
            guard lobbyProfile != nil else { return }
        }, onAfterUpdateWorldTransforms: { controller in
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
                        play: { Self.playProfileClip42($0, profile: profile, controller: controller) },
                        duration: { name in
                            controller.skeletonData.animations.first { $0.name == name }
                                .map { Double($0.duration) } ?? 0
                        }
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
                            if let bone = controller.skeleton.findBone(boneName: returningRig.bone) {
                                bone.x = Float(returningRig.origLocalPos.x * 100)
                                bone.y = Float(returningRig.origLocalPos.y * 100)
                            }
                        }
                        returningRigs.removeAll()
                        activeRig = rig
                        pointerDownAt = nil
                        if let clip = profile.clip(for: rig.ingClipRef) {
                            Self.playProfileClip42(clip, profile: profile, controller: controller)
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
                            Self.playProfileClip42(clip, profile: profile, controller: controller)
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
                    guard let bone = controller.skeleton.findBone(boneName: candidate.bone) else { return nil }
                    return SpineHeadHitTesting.viewPoint(
                        fromSkeletonPoint: CGPoint(x: CGFloat(bone.worldX), y: CGFloat(bone.worldY)),
                        controller: controller
                    )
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
                    skeleton: controller.skeleton,
                    controller: controller
                )
                let probe = talk.debugState(
                    hit: hit,
                    label: "\(rigState) · \(rigName)" + Self.motionSummary42(controller),
                    state: rigState,
                    overlays: overlays
                )
                onProfileProbe?(probe.hit, probe.label, probe.overlays)
                return
            }
            guard let pointerPosition else { return }
            let hit = SpineHeadHitTesting.hit(pointerPosition, skeleton: controller.skeleton, bounds: touchBounds)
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
                      let pet = controller.skeletonData.animations.first(where: { $0.name == petAnimation })
                else { return }
                NSLog("Spine pet started: %@", petAnimation)
                let currentEntry = controller.animationState.getCurrent(trackIndex: 0)
                let outgoingClip = currentEntry.flatMap { current in
                    lobbyProfile?.clips.values.first(where: { $0.clipName == current.animation.name })
                }
                let incomingClip = lobbyProfile?.clips.values.first(where: { $0.clipName == petAnimation })
                let petEntry = controller.animationState.setAnimation(trackIndex: 0, animation: pet, loop: true)
                if let incomingClip, let mixDuration = incomingClip.transitionMixDuration(from: outgoingClip) {
                    petEntry.mixDuration = mixDuration
                } else if lobbyProfile == nil {
                    petEntry.mixDuration = 0.25
                }
            }
        }, onAfterPaint: { _ in firstFrame.markDrawn() })
        let bounds = SpineViewport(
            size: viewportSize
        )
        let cameraBounds: CGRect
        if let sceneBounds = lobbyProfile?.sceneCameraBounds(viewportSize: viewportSize) {
            cameraBounds = sceneBounds
        } else {
            // No exported scene data: frame the idle pose bounds as a fallback.
            if let idle = drawable.skeletonData.findAnimation(name: requestedAnimation) {
                drawable.animationState.setAnimation(trackIndex: 0, animation: idle, loop: true)
                drawable.update(delta: 0)
            }
            let skeletonBounds = CGRect(bounds: drawable.skeleton.bounds)
            drawable.animationState.clearTracks()
            drawable.skeleton.setToSetupPose()
            cameraBounds = bounds.centeredBounds(
                minX: skeletonBounds.minX,
                minY: skeletonBounds.minY,
                width: skeletonBounds.width,
                height: skeletonBounds.height
            )
        }
        let view = Spine.SpineUIView(
            drawable: drawable,
            controller: controller,
            mode: .fit,
            boundsProvider: Spine.RawBounds(
                x: Double(cameraBounds.minX),
                y: Double(cameraBounds.minY),
                width: Double(cameraBounds.width),
                height: Double(cameraBounds.height)
            )
        )
        view.framebufferOnly = false
        view.sampleCount = SpineRenderingSettings.sampleCount()
        view.preferredFramesPerSecond = SpineRenderingSettings.frameRate
        var background: NSView?
        if let files = lobbyProfile?.backgroundFiles(besides: skeletonURL) {
            background = try await SpineBackgroundLayer.make42(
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
        onRigTargetProbe = { point, detail in
            host.updateRigTargetMarker(at: point, detail: detail)
        }
        onProfileProbe = { hit, detail, overlays in
            host.updateTouchResult(hit: hit, detail: detail, outline: [])
            host.updateColliderOverlays(overlays)
        }
        let idleAnimationName = petInteraction.idleAnimation
        host.playback = SpinePlaybackAccess(
            position: { [weak controller] in
                guard controllerIsInitialized, let controller, controller.drawable != nil,
                      let entry = controller.animationState.getCurrent(trackIndex: 0)
                else { return nil }
                let duration = Double(entry.animationEnd - entry.animationStart)
                guard duration > 0 else { return nil }
                let time = Double(entry.trackTime)
                return (entry.loop ? time.truncatingRemainder(dividingBy: duration) : min(time, duration), duration)
            },
            seek: { [weak controller] time in
                guard controllerIsInitialized, let controller, controller.drawable != nil else { return }
                controller.animationState.getCurrent(trackIndex: 0)?.trackTime = Float(time)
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
                pointerPosition = point.map { controller.toSkeletonCoordinates(position: $0) }
                profilePointerPosition = pointerPosition
                if point == nil {
                    pointerDownAt = nil
                    profileDragStartPosition = nil
                    if activeRig == nil { selectedRig = nil }
                }
                return
            }
            pointerIsPressed = isPressed
            pointerPosition = point.map { controller.toSkeletonCoordinates(position: $0) }
            if lobbyProfile != nil { profilePointerPosition = pointerPosition }
            if point == nil || !isPressed {
                isFollowingTouch = false
                onRigTargetProbe?(nil, "")
                let wasPetting = petting
                petting = false
                didLogTouchProbe = false
                guard wasPetting else { return }
                let endAnimation = petInteraction.petEndAnimation.flatMap { endName in
                    controller.skeletonData.animations.first(where: { $0.name == endName })
                }
                if let end = endAnimation {
                    let entry = controller.animationState.setAnimation(trackIndex: 0, animation: end, loop: false)
                    entry.mixDuration = 0.25
                    if let idle = controller.skeletonData.animations.first(where: { $0.name == idleAnimationName }) {
                        let idleEntry = controller.animationState.addAnimation(
                            trackIndex: 0,
                            animation: idle,
                            loop: true,
                            delay: 0
                        )
                        idleEntry.mixDuration = 0.25
                    }
                } else if let idle = controller.skeletonData.animations.first(where: { $0.name == idleAnimationName }) {
                    let entry = controller.animationState.setAnimation(trackIndex: 0, animation: idle, loop: true)
                    entry.mixDuration = 0.25
                }
            }
        }
        return SpineRuntimeView(view: host, metadata: metadata)
    }

    private static func profileTargetLocal(
        pointer: CGPoint,
        dragOrigin: CGPoint?,
        rig: LobbyInteractionProfile.DragRig,
        bone: Spine.Bone
    ) -> CGPoint {
        let pointerLocal: CGPoint
        let originLocal: CGPoint
        if let parent = bone.parent {
            let pointerValue = parent.worldToLocal(worldX: Float(pointer.x), worldY: Float(pointer.y))
            pointerLocal = CGPoint(x: CGFloat(pointerValue.x), y: CGFloat(pointerValue.y))
            if let dragOrigin {
                let originValue = parent.worldToLocal(worldX: Float(dragOrigin.x), worldY: Float(dragOrigin.y))
                originLocal = CGPoint(x: CGFloat(originValue.x), y: CGFloat(originValue.y))
            } else {
                originLocal = pointerLocal
            }
        } else {
            pointerLocal = pointer
            originLocal = dragOrigin ?? pointer
        }
        if rig.gameObject.lowercased().contains("eye") {
            // The eye point itself follows the pointer; there is no drag-start delta.
            return CGPoint(
                x: min(rig.maxLocalPos.x, max(rig.minLocalPos.x, pointerLocal.x / 100)) * 100,
                y: min(rig.maxLocalPos.y, max(rig.minLocalPos.y, pointerLocal.y / 100)) * 100
            )
        }
        let deltaX = (pointerLocal.x - originLocal.x) / 100
        let deltaY = (pointerLocal.y - originLocal.y) / 100
        return CGPoint(
            x: min(
                rig.maxLocalPos.x,
                max(rig.minLocalPos.x, rig.origLocalPos.x + deltaX + rig.boneCenterOffset.x)
            ) * 100,
            y: min(
                rig.maxLocalPos.y,
                max(rig.minLocalPos.y, rig.origLocalPos.y + deltaY + rig.boneCenterOffset.y)
            ) * 100
        )
    }

    /// Every track on every frame, e.g. " · T0 Idle_01 · T1 - · T2 Pat_01_A", so empty tracks show too.
    private static func motionSummary42(_ controller: Spine.SpineController) -> String {
        let names = (0 ..< 5).map { track in
            "T\(track) " + (controller.animationState.getCurrent(trackIndex: Int32(track))?.animation.name ?? "-")
        }
        return " · " + names.joined(separator: " · ")
    }

    /// Blend time for clips that do not set their own, matching the 0.2s default of the original runtime.
    private static let profileDefaultMix: Float = 0.2

    private static func playProfileClip42(
        _ clip: LobbyInteractionProfile.LobbyClip,
        profile: LobbyInteractionProfile,
        controller: Spine.SpineController
    ) {
        let animations = controller.skeletonData.animations
        guard let animation = animations.first(where: { $0.name == clip.clipName }) else { return }
        let currentEntry = controller.animationState.getCurrent(trackIndex: Int32(clip.track))
        let outgoingClip = currentEntry.flatMap { current in
            profile.clips.values.first(where: { $0.clipName == current.animation.name })
        }
        let entry = controller.animationState.setAnimation(
            trackIndex: Int32(clip.track),
            animation: animation,
            loop: clip.loop != 0
        )
        if let mixDuration = clip.transitionMixDuration(from: outgoingClip) {
            entry.mixDuration = mixDuration
        }
        Self.releaseTrackWhenFinished42(clip, controller: controller)
        for syncedName in clip.syncPlayClipObjects {
            let name = syncedName.split(separator: "-").last.map(String.init) ?? syncedName
            guard let synced = profile.clips.values.first(where: { $0.clipName == name }),
                  let syncedAnimation = controller.skeletonData.animations.first(where: { $0.name == synced.clipName })
            else { continue }
            let currentSyncedEntry = controller.animationState.getCurrent(trackIndex: Int32(synced.track))
            let outgoingSyncedClip = currentSyncedEntry.flatMap { current in
                profile.clips.values.first(where: { $0.clipName == current.animation.name })
            }
            let syncedEntry = controller.animationState.setAnimation(
                trackIndex: Int32(synced.track),
                animation: syncedAnimation,
                loop: synced.loop != 0
            )
            if let mixDuration = synced.transitionMixDuration(from: outgoingSyncedClip) {
                syncedEntry.mixDuration = mixDuration
            }
            Self.releaseTrackWhenFinished42(synced, controller: controller)
        }
        guard clip.finishMode == "PlayNext",
              let nextName = clip.nextClipObject?.split(separator: "-").last.map(String.init),
              let nextClip = profile.clips.values.first(where: { $0.clipName == nextName }),
              let nextAnimation = animations.first(where: { $0.name == nextClip.clipName }) else { return }
        let nextEntry = controller.animationState.addAnimation(
            trackIndex: Int32(nextClip.track),
            animation: nextAnimation,
            loop: nextClip.loop != 0,
            delay: 0
        )
        if let mixDuration = nextClip.transitionMixDuration(from: clip) {
            nextEntry.mixDuration = mixDuration
        }
        releaseTrackWhenFinished42(nextClip, controller: controller)
    }

    /// A one-shot clip on an overlay track must not keep its last pose once it ends, or it would hide the
    /// next clip on a lower track (a finished `PatEnd_01_A` would otherwise keep the eyes open on the next pat).
    private static func releaseTrackWhenFinished42(
        _ clip: LobbyInteractionProfile.LobbyClip,
        controller: Spine.SpineController
    ) {
        guard clip.track != 0, clip.loop == 0, clip.finishMode != "PlayNext" else { return }
        _ = controller.animationState.addEmptyAnimation(
            trackIndex: Int32(clip.track),
            mixDuration: profileDefaultMix,
            delay: 0
        )
    }

    private static func playDefaultProfileSequence42(
        profile: LobbyInteractionProfile?,
        requestedAnimation: String,
        controller: Spine.SpineController
    ) -> Bool {
        guard let sequence = profile?.defaultAnimationSequence,
              requestedAnimation == sequence.intro.clipName,
              let intro = controller.skeletonData.animations.first(where: { $0.name == sequence.intro.clipName }),
              let idle = controller.skeletonData.animations.first(where: { $0.name == sequence.idle.clipName })
        else {
            return false
        }
        let introEntry = controller.animationState.setAnimation(
            trackIndex: Int32(sequence.intro.track),
            animation: intro,
            loop: false
        )
        if let mixDuration = sequence.intro.transitionMixDuration(from: nil) {
            introEntry.mixDuration = mixDuration
        }
        let idleEntry = controller.animationState.addAnimation(
            trackIndex: Int32(sequence.idle.track),
            animation: idle,
            loop: true,
            delay: 0
        )
        if let mixDuration = sequence.idle.transitionMixDuration(from: sequence.intro) {
            idleEntry.mixDuration = mixDuration
        }
        return true
    }
}

@MainActor
// swiftlint:disable:next type_body_length
private struct Spine43RuntimeAdapter: SpineRuntimeAdapter {
    let runtimeVersion = "4.3"

    // Spine wires the drawable to its controller from the view lifecycle.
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
        let drawable = try await SpineiOS.SkeletonDrawableWrapper.fromFile(
            atlasFile: atlasURL,
            skeletonFile: skeletonURL
        )
        let interactionTargetName = lobbyProfile?.dragRigs.first?.bone
        let metadata = SpineAnimationMetadata(
            animations: (0 ..< drawable.skeletonData.animations.count).compactMap { index in
                drawable.skeletonData.animations[index].map { animation in
                    SpineAnimationInfo(name: animation.name, duration: Double(animation.duration))
                }
            },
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
        let touchBounds = SpineSwift.SkeletonBounds()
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
        let controller = SpineiOS.SpineController(onInitialized: { controller in
            controllerIsInitialized = true
            controller.animationStateData.defaultMix = lobbyProfile == nil ? 0.25 : Self.profileDefaultMix
            guard controller.skeletonData.animations.count > 0,
                  let selectedAnimation = (0 ..< controller.skeletonData.animations.count)
                      .compactMap({ controller.skeletonData.animations[$0] })
                      .first(where: { $0.name == requestedAnimation })
                      ?? controller.skeletonData.animations[0]
            else { return }
            if lobbyProfile == nil, let petName = petInteraction.petAnimation {
                controller.animationStateData.setMix(selectedAnimation.name, petName, 0.25)
                controller.animationStateData.setMix(petName, selectedAnimation.name, 0.25)
            }
            if !Self.playDefaultProfileSequence43(
                profile: lobbyProfile,
                requestedAnimation: requestedAnimation,
                controller: controller
            ) {
                _ = controller.animationState.setAnimation(0, selectedAnimation.name, true)
            }
        }, onBeforeUpdateWorldTransforms: { controller in
            let now = ProcessInfo.processInfo.systemUptime
            let frameDelta = min(0.1, max(0, now - lastProfileUpdateTime))
            lastProfileUpdateTime = now
            if let rig = activeRig, let bone = controller.skeleton.findBone(rig.bone) {
                let target: CGPoint
                if profileDragPressed, let pointerPosition = profilePointerPosition {
                    let pointerLocal: CGPoint
                    let originLocal: CGPoint
                    if let parent = bone.parent {
                        let pointerValue = parent.appliedPose.worldToLocal(
                            worldX: Float(pointerPosition.x),
                            worldY: Float(pointerPosition.y)
                        )
                        pointerLocal = CGPoint(x: CGFloat(pointerValue.x), y: CGFloat(pointerValue.y))
                        if let dragOrigin = profileDragStartPosition {
                            let originValue = parent.appliedPose.worldToLocal(
                                worldX: Float(dragOrigin.x),
                                worldY: Float(dragOrigin.y)
                            )
                            originLocal = CGPoint(x: CGFloat(originValue.x), y: CGFloat(originValue.y))
                        } else {
                            originLocal = pointerLocal
                        }
                    } else {
                        pointerLocal = pointerPosition
                        originLocal = profileDragStartPosition ?? pointerPosition
                    }
                    let isEye = rig.gameObject.lowercased().contains("eye")
                    // The eye point itself follows the pointer; other rigs move by the drag-start delta.
                    let deltaX = isEye ? 0 : (pointerLocal.x - originLocal.x) / 100
                    let deltaY = isEye ? 0 : (pointerLocal.y - originLocal.y) / 100
                    let base = isEye
                        ? CGPoint(x: pointerLocal.x / 100, y: pointerLocal.y / 100)
                        : CGPoint(
                            x: rig.origLocalPos.x + rig.boneCenterOffset.x,
                            y: rig.origLocalPos.y + rig.boneCenterOffset.y
                        )
                    target = CGPoint(
                        x: min(
                            rig.maxLocalPos.x,
                            max(rig.minLocalPos.x, base.x + deltaX)
                        ) * 100,
                        y: min(
                            rig.maxLocalPos.y,
                            max(rig.minLocalPos.y, base.y + deltaY)
                        ) * 100
                    )
                } else {
                    target = CGPoint(x: rig.origLocalPos.x * 100, y: rig.origLocalPos.y * 100)
                }
                let followSpeed = profileDragPressed ? rig.followDragSpeed01 : rig.followReleaseSpeed01
                let fraction = Float(min(1, max(0, followSpeed * frameDelta * 60)))
                bone.pose.x += (Float(target.x) - bone.pose.x) * fraction
                bone.pose.y += (Float(target.y) - bone.pose.y) * fraction
            }
            for (pathID, rig) in Array(returningRigs) {
                guard let bone = controller.skeleton.findBone(rig.bone) else {
                    returningRigs.removeValue(forKey: pathID)
                    continue
                }
                let targetX = Float(rig.origLocalPos.x * 100)
                let targetY = Float(rig.origLocalPos.y * 100)
                let fraction = Float(min(1, max(0, rig.followReleaseSpeed01 * frameDelta * 60)))
                bone.pose.x += (targetX - bone.pose.x) * fraction
                bone.pose.y += (targetY - bone.pose.y) * fraction
                if hypot(Double(bone.pose.x - targetX), Double(bone.pose.y - targetY)) < 0.01 {
                    returningRigs.removeValue(forKey: pathID)
                }
            }
            guard lobbyProfile != nil else { return }
        }, onAfterUpdateWorldTransforms: { controller in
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
                        duration: { name in
                            (0 ..< controller.skeletonData.animations.count)
                                .compactMap { controller.skeletonData.animations[$0] }
                                .first { $0.name == name }.map { Double($0.duration) } ?? 0
                        }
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
                            if let bone = controller.skeleton.findBone(returningRig.bone) {
                                bone.pose.x = Float(returningRig.origLocalPos.x * 100)
                                bone.pose.y = Float(returningRig.origLocalPos.y * 100)
                            }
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
                    guard let bone = controller.skeleton.findBone(candidate.bone) else { return nil }
                    return SpineHeadHitTesting.viewPoint(
                        fromSkeletonPoint: CGPoint(
                            x: CGFloat(bone.appliedPose.worldX),
                            y: CGFloat(bone.appliedPose.worldY)
                        ),
                        controller: controller
                    )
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
                    skeleton: controller.skeleton,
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
            let hit = SpineHeadHitTesting.hit(pointerPosition, skeleton: controller.skeleton, bounds: touchBounds)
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
                guard let petAnimation = petInteraction.petAnimation else { return }
                NSLog("Spine pet started: %@", petAnimation)
                let currentEntry = controller.animationState.getTrack(0)
                let outgoingClip = currentEntry.flatMap { current in
                    lobbyProfile?.clips.values.first(where: { $0.clipName == current.animation.name })
                }
                let incomingClip = lobbyProfile?.clips.values.first(where: { $0.clipName == petAnimation })
                let petEntry = controller.animationState.setAnimation(0, petAnimation, true)
                if let incomingClip, let mixDuration = incomingClip.transitionMixDuration(from: outgoingClip) {
                    petEntry.setMixDuration = mixDuration
                } else if lobbyProfile == nil {
                    petEntry.setMixDuration = 0.25
                }
            }
        }, onAfterPaint: { _ in firstFrame.markDrawn() })
        let bounds = SpineViewport(
            size: viewportSize
        )
        let cameraBounds: CGRect
        if let sceneBounds = lobbyProfile?.sceneCameraBounds(viewportSize: viewportSize) {
            cameraBounds = sceneBounds
        } else {
            // No exported scene data: frame the idle pose bounds as a fallback.
            let hasRequestedAnimation = (0 ..< drawable.skeletonData.animations.count)
                .contains { drawable.skeletonData.animations[$0]?.name == requestedAnimation }
            if hasRequestedAnimation {
                drawable.animationState.setAnimation(0, requestedAnimation, true)
                drawable.update(delta: 0)
            }
            let skeletonBounds = CGRect(bounds: drawable.skeleton.bounds)
            drawable.animationState.clearTracks()
            cameraBounds = bounds.centeredBounds(
                minX: skeletonBounds.minX,
                minY: skeletonBounds.minY,
                width: skeletonBounds.width,
                height: skeletonBounds.height
            )
        }
        let view = SpineiOS.SpineUIView(
            drawable: drawable,
            controller: controller,
            mode: .fit,
            boundsProvider: SpineiOS.RawBounds(
                x: Double(cameraBounds.minX),
                y: Double(cameraBounds.minY),
                width: Double(cameraBounds.width),
                height: Double(cameraBounds.height)
            )
        )
        view.framebufferOnly = false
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
                guard controllerIsInitialized, let controller, controller.drawable != nil,
                      let entry = controller.animationState.getTrack(0)
                else { return nil }
                let duration = Double(entry.animationEnd - entry.animationStart)
                guard duration > 0 else { return nil }
                let time = Double(entry.trackTime)
                return (entry.loop ? time.truncatingRemainder(dividingBy: duration) : min(time, duration), duration)
            },
            seek: { [weak controller] time in
                guard controllerIsInitialized, let controller, controller.drawable != nil else { return }
                controller.animationState.getTrack(0)?.trackTime = Float(time)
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
                pointerPosition = point.map { controller.toSkeletonCoordinates(position: $0) }
                profilePointerPosition = pointerPosition
                if point == nil {
                    pointerDownAt = nil
                    profileDragStartPosition = nil
                    if activeRig == nil { selectedRig = nil }
                }
                return
            }
            pointerIsPressed = isPressed
            pointerPosition = point.map { controller.toSkeletonCoordinates(position: $0) }
            if point == nil || !isPressed {
                isFollowingTouch = false
                onRigTargetProbe?(nil, "")
                let wasPetting = petting
                petting = false
                didLogTouchProbe = false
                guard wasPetting else { return }
                if let endName = petInteraction.petEndAnimation {
                    _ = controller.animationState.setAnimation(0, endName, false)
                    _ = controller.animationState.addAnimation(0, petInteraction.idleAnimation, true, 0)
                } else {
                    _ = controller.animationState.setAnimation(0, petInteraction.idleAnimation, true)
                }
            }
        }
        return SpineRuntimeView(view: host, metadata: metadata)
    }

    private static func motionSummary43(_ controller: SpineiOS.SpineController) -> String {
        let names = (0 ..< 5).map { track in
            "T\(track) " + (controller.animationState.getTrack(track)?.animation.name ?? "-")
        }
        return " · " + names.joined(separator: " · ")
    }

    private static let profileDefaultMix: Float = 0.2

    private static func playProfileClip43(
        _ clip: LobbyInteractionProfile.LobbyClip,
        profile: LobbyInteractionProfile,
        controller: SpineiOS.SpineController
    ) {
        let currentEntry = controller.animationState.getTrack(clip.track)
        let outgoingClip = currentEntry.flatMap { current in
            profile.clips.values.first(where: { $0.clipName == current.animation.name })
        }
        let entry = controller.animationState.setAnimation(clip.track, clip.clipName, clip.loop != 0)
        if let mixDuration = clip.transitionMixDuration(from: outgoingClip) {
            entry.setMixDuration = mixDuration
        }
        Self.releaseTrackWhenFinished43(clip, controller: controller)
        for syncedName in clip.syncPlayClipObjects {
            let name = syncedName.split(separator: "-").last.map(String.init) ?? syncedName
            guard let synced = profile.clips.values.first(where: { $0.clipName == name }) else { continue }
            let currentSyncedEntry = controller.animationState.getTrack(synced.track)
            let outgoingSyncedClip = currentSyncedEntry.flatMap { current in
                profile.clips.values.first(where: { $0.clipName == current.animation.name })
            }
            let syncedEntry = controller.animationState.setAnimation(synced.track, synced.clipName, synced.loop != 0)
            if let mixDuration = synced.transitionMixDuration(from: outgoingSyncedClip) {
                syncedEntry.setMixDuration = mixDuration
            }
            Self.releaseTrackWhenFinished43(synced, controller: controller)
        }
        guard clip.finishMode == "PlayNext",
              let nextName = clip.nextClipObject?.split(separator: "-").last.map(String.init) ?? nil,
              let nextClip = profile.clips.values.first(where: { $0.clipName == nextName }) else { return }
        let nextEntry = controller.animationState.addAnimation(
            nextClip.track,
            nextClip.clipName,
            nextClip.loop != 0,
            0
        )
        if let mixDuration = nextClip.transitionMixDuration(from: clip) {
            nextEntry.setMixDuration = mixDuration
        }
        releaseTrackWhenFinished43(nextClip, controller: controller)
    }

    /// See `releaseTrackWhenFinished42`: a finished one-shot overlay clip must not keep its last pose.
    private static func releaseTrackWhenFinished43(
        _ clip: LobbyInteractionProfile.LobbyClip,
        controller: SpineiOS.SpineController
    ) {
        guard clip.track != 0, clip.loop == 0, clip.finishMode != "PlayNext" else { return }
        _ = controller.animationState.addEmptyAnimation(clip.track, profileDefaultMix, 0)
    }

    private static func playDefaultProfileSequence43(
        profile: LobbyInteractionProfile?,
        requestedAnimation: String,
        controller: SpineiOS.SpineController
    ) -> Bool {
        guard let sequence = profile?.defaultAnimationSequence,
              requestedAnimation == sequence.intro.clipName else { return false }
        let introEntry = controller.animationState.setAnimation(sequence.intro.track, sequence.intro.clipName, false)
        if let mixDuration = sequence.intro.transitionMixDuration(from: nil) {
            introEntry.setMixDuration = mixDuration
        }
        let idleEntry = controller.animationState.addAnimation(sequence.idle.track, sequence.idle.clipName, true, 0)
        if let mixDuration = sequence.idle.transitionMixDuration(from: sequence.intro) {
            idleEntry.setMixDuration = mixDuration
        }
        return true
    }
}

struct SpinePlacement: Equatable {
    var scale: CGFloat = 1
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
}

private struct SpineViewport {
    let size: CGSize

    // Assumption: the source scene uses an orthographic camera framed to the full display.
    // RawBounds is the camera world rectangle used to map desktop pointer positions into rig space.

    func centeredBounds(
        minX: CGFloat,
        minY: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) -> CGRect {
        let viewportAspect = max(0.01, size.width / max(1, size.height))
        let artAspect = max(0.01, width / max(1, height))
        let contentFraction: CGFloat = 0.92
        let cameraWidth: CGFloat
        let cameraHeight: CGFloat
        if artAspect > viewportAspect {
            cameraWidth = max(1, width / contentFraction)
            cameraHeight = max(1, cameraWidth / viewportAspect)
        } else {
            cameraHeight = max(1, height / contentFraction)
            cameraWidth = max(1, cameraHeight * viewportAspect)
        }
        return CGRect(
            x: minX + (width - cameraWidth) / 2,
            y: minY + (height - cameraHeight) / 2,
            width: cameraWidth,
            height: cameraHeight
        )
    }
}

@MainActor
final class DesktopSpineWindow: NSWindow {
    init(screen: NSScreen, content: NSView) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        content.autoresizingMask = [.width, .height]
        contentView = content
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateRenderingPause() }
        }
    }

    /// Stops Metal rendering while the wallpaper is fully covered, for example by a full-screen app.
    private func updateRenderingPause() {
        NSLog("Desktop window occlusion visible=%d", occlusionState.contains(.visible) ? 1 : 0)
        (contentView as? SpineInteractionHostView)?.setRenderingAllowed(occlusionState.contains(.visible))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func handleDesktopPointer(screenPoint: CGPoint?, isPressed: Bool) {
        let localPoint = screenPoint.map { screenPoint in
            let windowPoint = CGPoint(x: screenPoint.x - frame.minX, y: screenPoint.y - frame.minY)
            return contentView?.convert(windowPoint, from: nil) ?? windowPoint
        }
        (contentView as? SpineInteractionHandling)?.movePointer(to: localPoint, isPressed: isPressed)
    }
}
