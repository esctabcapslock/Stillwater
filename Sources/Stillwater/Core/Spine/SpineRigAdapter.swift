import AppKit
import Metal
import StillwaterSpineMetal

/// Builds the interactive character view for one runtime version. All behavior lives here; the version only
/// decides how a character is loaded (see ``SpineSceneBackend``).
@MainActor
struct SpineRigAdapter<Backend: SpineSceneBackend>: SpineRuntimeAdapter {
    var runtimeVersion: String { Backend.runtimeVersion }

    func loadAssets(
        atlasURL: URL,
        skeletonURL: URL,
        interaction: StillwaterInteraction?,
        backgroundAtlasURL: URL?
    ) async throws -> SpineRuntimeAssets {
        let character = try await Backend.loadAsset(atlasURL: atlasURL, skeletonURL: skeletonURL)
        var background: (any SpineRigAsset)?
        if let files = interaction?.backgroundFiles(besides: skeletonURL) {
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
        interaction: StillwaterInteraction?,
        audio: InteractionAudio?
    ) throws -> SpineRuntimeView {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw NSError(domain: "Stillwater.SpineRenderer", code: 1)
        }
        let scene = assets.character.makeScene()
        let metadata = SpineAnimationMetadata(
            animations: scene.animations,
            interactionTargetBone: interaction?.targetBone,
            defaultAnimation: interaction?.defaultAnimationName
        )
        let petInteraction = SpinePetInteraction(animations: metadata.animations, selectedAnimation: animation)
        let runner = interaction.map { InteractionRunner(model: $0) }
        if let runner, let audio {
            let base = interaction?.baseURL
            let types = interaction?.audioTypes ?? []
            runner.playSound = { [weak audio] sound in
                audio?.play(sound, baseURL: base, type: types.first { $0.id == sound.audioType })
            }
        }
        var lastPoseTime = ProcessInfo.processInfo.systemUptime
        var pointerPosition: CGPoint?
        var pointerIsPressed = false
        var isFollowingTouch = false
        var didLogTouchProbe = false
        var onTouchProbe: ((SpineTouchHit) -> Void)?
        var onProfileProbe: ((Bool, String, [SpineColliderDebugShape]) -> Void)?
        var onRigTargetProbe: ((CGPoint?, String) -> Void)?
        var showsDebugOutput: () -> Bool = { false }
        let interactionTargetName = metadata.interactionTargetBone
        let requestedAnimation = animation.isEmpty
            ? interaction?.defaultAnimationName ?? petInteraction.idleAnimation
            : animation
        var controllerIsInitialized = false
        let firstFrame = FirstFrameSignal()

        let cameraBounds = interaction?.cameraBounds(viewportSize: viewportSize)
            ?? Self.idlePoseCameraBounds(of: scene, animation: requestedAnimation, viewportSize: viewportSize)
        scene.visibleRegion = cameraBounds
        scene.on(.prepare) { scene in
            controllerIsInitialized = true
            scene.defaultMix = interaction.map { Float($0.defaultMix) } ?? 0.25
            guard let selectedAnimation = scene.animation(named: requestedAnimation)?.name
                ?? scene.animations.first?.name
            else { return }
            let petAnimation = petInteraction.petAnimation.flatMap { scene.animation(named: $0)?.name }
                ?? selectedAnimation
            if interaction == nil {
                scene.setMix(from: selectedAnimation, to: petAnimation, duration: 0.25)
                scene.setMix(from: petAnimation, to: selectedAnimation, duration: 0.25)
            }
            if let runner, runner.canRunStart(for: requestedAnimation, scene: scene) {
                runner.runStart(scene: scene, includingAnimations: true)
            } else {
                scene.play(selectedAnimation, track: 0, loop: true)
                runner?.runStart(scene: scene, includingAnimations: false)
            }
        }
        if let runner {
            scene.on(.posed) { scene in
                let now = ProcessInfo.processInfo.systemUptime
                let frameDelta = min(0.1, max(0, now - lastPoseTime))
                lastPoseTime = now
                runner.pose(scene: scene, delta: frameDelta)
            }
        }
        scene.on(.settled) { scene in
            if let runner {
                let probe = runner.settle(
                    scene: scene,
                    showsTarget: debugOverlayEnabled,
                    debug: showsDebugOutput()
                )
                onRigTargetProbe?(probe.targetPoint, probe.targetDetail)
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
        showsDebugOutput = { [weak host] in host?.showsDebugOutput ?? false }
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
                let position = entry.loop ? time.truncatingRemainder(dividingBy: duration) : min(time, duration)
                return PlaybackPosition(time: position, duration: duration, loops: entry.loop)
            },
            seek: { [weak scene] time in
                guard controllerIsInitialized, let scene else { return }
                scene.current(track: 0)?.trackTime = Float(time)
            }
        )
        host.onPointerMove = { (point: CGPoint?, isPressed: Bool) in
            guard controllerIsInitialized else { return }
            if let runner {
                pointerIsPressed = isPressed
                runner.setPointer(point.map { scene.skeletonPoint(fromView: $0) }, pressed: isPressed)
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
}
