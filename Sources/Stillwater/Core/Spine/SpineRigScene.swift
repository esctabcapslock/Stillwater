import AppKit
import StillwaterSpineMetal

/// One animation playing or queued on a track. Valid only until the instance next advances, so it is read at once.
/// Implemented by each runtime version's track type.
protocol SpineTrackHandle {
    var animationName: String? { get }
    var loop: Bool { get }
    var animationStart: Float { get }
    var animationEnd: Float { get }
    var trackTime: Float { get nonmutating set }
    var mixDuration: Float { get nonmutating set }
}

/// A bone of the skeleton. Implemented by each runtime version's bone type.
protocol SpineBoneHandle {
    /// Position relative to the parent bone.
    var localPosition: CGPoint { get nonmutating set }
    /// Position in skeleton coordinates from the last world transform update.
    var worldPosition: CGPoint { get }
    /// Converts a skeleton point into the parent bone's space; nil for a root bone.
    func parentLocalConverter() -> ((CGPoint) -> CGPoint)?
}

/// What the shared adapter needs from one loaded character, whichever runtime version drives it.
/// Animations are named rather than passed as objects, so a name that the skeleton lacks is skipped.
///
/// Each runtime version supplies one implementation in its own file, which imports only that version's module.
@MainActor
protocol SpineRigScene: SpineFrameDriver {
    var animations: [SpineAnimationInfo] { get }
    func animation(named name: String) -> SpineAnimationInfo?

    /// Crossfade time for pairs of animations without their own.
    var defaultMix: Float { get set }
    func setMix(from: String, to: String, duration: Float)

    /// Replaces what plays on the track. Nil when the skeleton has no such animation.
    @discardableResult
    func play(_ name: String, track: Int, loop: Bool) -> (any SpineTrackHandle)?
    /// Queues the animation after the ones already on the track. Nil when the skeleton has no such animation.
    @discardableResult
    func enqueue(_ name: String, track: Int, loop: Bool) -> (any SpineTrackHandle)?
    /// Queues a fade to the setup pose, which then leaves the track empty.
    func enqueueRelease(track: Int, mixDuration: Float)
    func current(track: Int) -> (any SpineTrackHandle)?

    func bone(named name: String) -> (any SpineBoneHandle)?
    /// The bounding boxes in their current world pose, each tested against `point` (skeleton coordinates).
    func hitBoxes(testing point: CGPoint) -> [SpineTouchCandidate]

    /// Computes world transforms for the current pose without advancing time.
    func poseWorldTransforms()
    var skeletonBounds: CGRect { get }
    func clearTracks()
    func resetToSetupPose()

    /// Calls `handler` whenever a frame reaches `phase`. The scene is passed in so handlers need not capture it.
    func on(_ phase: SpineFramePhase, perform handler: @escaping (any SpineRigScene) -> Void)
}

/// A character's loaded data: skeleton, animations and page textures. One asset serves every view of the
/// character, for example one per display, while each scene keeps its own pose, tracks and camera.
@MainActor
protocol SpineRigAsset: AnyObject {
    func makeScene() -> any SpineRigScene
}

/// A runtime version: how to load its characters.
@MainActor
protocol SpineSceneBackend {
    static var runtimeVersion: String { get }
    static func loadAsset(atlasURL: URL, skeletonURL: URL) async throws -> any SpineRigAsset
}

/// Hands the view's frame driver calls to the runtime version's own controller, so the scene itself is what the
/// view holds on to and the version-specific controller lives exactly as long as the view.
@MainActor
class SpineSceneBase: SpineFrameDriver {
    private let driver: SpineFrameDriver

    init(driver: SpineFrameDriver) {
        self.driver = driver
    }

    var frameSource: SpineFrameSource { driver.frameSource }
    var blendSpace: SpineBlendSpace { driver.blendSpace }
    var viewSize: CGSize { driver.viewSize }

    var visibleRegion: CGRect {
        get { driver.visibleRegion }
        set { driver.visibleRegion = newValue }
    }

    func prepareFrame(delta: Float, viewSize: CGSize) {
        driver.prepareFrame(delta: delta, viewSize: viewSize)
    }

    func finishFrame() {
        driver.finishFrame()
    }
}
