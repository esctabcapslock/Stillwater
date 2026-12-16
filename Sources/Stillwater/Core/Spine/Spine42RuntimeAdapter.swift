import AppKit
import StillwaterSpine42

typealias Spine42RuntimeAdapter = SpineRigAdapter<Spine42Backend>

enum Spine42Backend: SpineSceneBackend {
    static let runtimeVersion = "4.2"

    static func loadAsset(atlasURL: URL, skeletonURL: URL) async throws -> any SpineRigAsset {
        let asset = try await SpineAsset.load(atlasURL: atlasURL, skeletonURL: skeletonURL, blendSpace: .linear)
        return Spine42RigAsset(asset: asset)
    }
}

/// A character loaded with the Spine 4.2 runtime.
@MainActor
final class Spine42RigAsset: SpineRigAsset {
    private let asset: SpineAsset

    init(asset: SpineAsset) {
        self.asset = asset
    }

    func makeScene() -> any SpineRigScene {
        Spine42Scene(instance: SpineInstance(asset: asset))
    }
}

/// A character driven by the Spine 4.2 runtime.
@MainActor
final class Spine42Scene: SpineSceneBase, SpineRigScene {
    let controller: SpineSceneController
    private let hitTester = SpineHitTester()

    init(instance: SpineInstance) {
        // The adapter sets the visible region once it has framed the character.
        controller = SpineSceneController(instance: instance, visibleRegion: .zero)
        super.init(driver: controller)
    }

    var animations: [SpineAnimationInfo] { controller.animations.map(Self.info) }

    func animation(named name: String) -> SpineAnimationInfo? { controller.animation(named: name).map(Self.info) }

    private static func info(_ animation: SpineAnimation) -> SpineAnimationInfo {
        SpineAnimationInfo(name: animation.name, duration: Double(animation.duration))
    }

    var defaultMix: Float {
        get { controller.playback.defaultMix }
        set { controller.playback.defaultMix = newValue }
    }

    func setMix(from: String, to: String, duration: Float) {
        guard let from = controller.animation(named: from), let to = controller.animation(named: to) else { return }
        controller.playback.setMix(from: from, to: to, duration: duration)
    }

    func play(_ name: String, track: Int, loop: Bool) -> (any SpineTrackHandle)? {
        controller.animation(named: name).map { controller.playback.play($0, track: track, loop: loop) }
    }

    func enqueue(_ name: String, track: Int, loop: Bool) -> (any SpineTrackHandle)? {
        controller.animation(named: name).map { controller.playback.enqueue($0, track: track, loop: loop) }
    }

    func enqueueRelease(track: Int, mixDuration: Float) {
        controller.playback.enqueueRelease(track: track, mixDuration: mixDuration)
    }

    func current(track: Int) -> (any SpineTrackHandle)? { controller.playback.current(track: track) }

    func bone(named name: String) -> (any SpineBoneHandle)? { controller.skeleton.bone(named: name) }

    func hitBoxes(testing point: CGPoint) -> [SpineTouchCandidate] {
        hitTester.boxes(in: controller.instance, testing: point).map {
            SpineTouchCandidate(name: $0.name, outline: $0.outline, containsPoint: $0.containsPoint)
        }
    }

    func poseWorldTransforms() { controller.instance.step(by: 0) }
    var skeletonBounds: CGRect { controller.skeleton.bounds }
    func clearTracks() { controller.playback.stopAll() }
    func resetToSetupPose() { controller.skeleton.resetToSetupPose() }

    func on(_ phase: SpineFramePhase, perform handler: @escaping (any SpineRigScene) -> Void) {
        controller.on(phase) { [weak self] _ in
            if let self { handler(self) }
        }
    }
}

extension SpineTrack: SpineTrackHandle {}

extension SpineBone: SpineBoneHandle {
    func parentLocalConverter() -> ((CGPoint) -> CGPoint)? {
        parent.map { parent in { parent.localPoint(fromWorld: $0) } }
    }
}
