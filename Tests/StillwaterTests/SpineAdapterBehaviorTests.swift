@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// Pins what both runtime adapters do with a character, through the same seams the app uses: the view they return,
/// its pointer callback, the frame driver and the debug label. Paths come from `SPINE42_SKELETON`/`SPINE42_ATLAS`
/// (a lobby export folder, whose JSON files hold the interaction profile) and `SPINE43_SKELETON`/`SPINE43_ATLAS`;
/// tests skip without them.
@MainActor
final class SpineAdapterBehaviorTests: XCTestCase {
    private static let viewport = CGSize(width: 1280, height: 800)

    func testLobbyLabelFollowsHoverPressAndRelease() async throws {
        let scene = try await lobbyScene()
        let rig = try XCTUnwrap(scene.profile.hitPriorityRigs.first)
        let point = try XCTUnwrap(scene.pointInside(rig))

        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · none"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(1)
        XCTAssertTrue(scene.label.hasPrefix("Hover · \(rig.gameObject) · \(rig.bone)"), scene.label)

        scene.movePointer(to: point, pressed: true)
        scene.runFrames(1)
        XCTAssertTrue(scene.label.hasPrefix("Selected · \(rig.gameObject) · \(rig.bone)"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · "), scene.label)

        scene.movePointer(to: nil, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · none"), scene.label)
    }

    func testHoldingARigPlaysItsDragClipAndReleasingPlaysTheEndClip() async throws {
        let scene = try await lobbyScene()
        let rig = try XCTUnwrap(scene.profile.hitPriorityRigs.first)
        let ing = try XCTUnwrap(scene.profile.clip(for: rig.ingClipRef))
        let end = try XCTUnwrap(scene.profile.clip(for: rig.endClipRef))
        let point = try XCTUnwrap(scene.pointInside(rig))
        scene.runFrames(2)
        XCTAssertFalse(scene.label.contains("T\(ing.track) \(ing.clipName)"), scene.label)

        scene.movePointer(to: point, pressed: true)
        scene.runFrames(1)
        try await Task.sleep(nanoseconds: UInt64((rig.triggerDelay + 0.05) * 1_000_000_000))
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(ing.track) \(ing.clipName)"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(end.track) \(end.clipName)"), scene.label)
    }

    func testProfileStartsItsDefaultSequenceOnTheFirstFrame() async throws {
        let scene = try await lobbyScene()
        let sequence = try XCTUnwrap(scene.profile.defaultAnimationSequence)
        XCTAssertEqual(scene.runtime.metadata.defaultAnimation, scene.profile.defaultAnimationName)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(sequence.intro.track) \(sequence.intro.clipName)"), scene.label)
    }

    func testProfileSetsTheDragTargetBoneOfTheFirstPriorityRig() async throws {
        let scene = try await lobbyScene()
        XCTAssertEqual(scene.runtime.metadata.interactionTargetBone, scene.profile.preferredDragRig?.bone)
    }

    func testPlainSkeletonsPlayTheRequestedAnimationAndFrameTheirBounds() async throws {
        for backend in try backends() {
            let runtime = try await backend.adapter.makeView(
                atlasURL: backend.atlas,
                skeletonURL: backend.skeleton,
                placement: SpinePlacement(),
                viewportSize: Self.viewport,
                animation: backend.animation,
                showsPointerMarker: false,
                debugOverlayEnabled: false,
                interaction: nil,
                backgroundAtlasURL: nil
            )
            let view = try XCTUnwrap(metalView(in: runtime.view))
            let host = try XCTUnwrap(runtime.view as? SpineInteractionHostView)
            XCTAssertNil(host.playback?.position(), "nothing plays before the first frame")
            view.controller.prepareFrame(delta: 1 / 60, viewSize: Self.viewport)
            let duration = try XCTUnwrap(runtime.metadata.animations.first { $0.name == backend.animation }).duration
            XCTAssertEqual(try XCTUnwrap(host.playback?.position()).duration, duration, accuracy: 0.001)
            let region = view.visibleRegion
            XCTAssertEqual(region.width / region.height, Self.viewport.width / Self.viewport.height, accuracy: 0.001)
            XCTAssertNil(runtime.metadata.interactionTargetBone, "no profile, no drag bone")
        }
    }

    /// Both versions frame a character without scene data by posing its first frame, then restore the setup pose,
    /// so the first real frame starts clean. Spineboy's hip moves in `run`, which makes a leftover pose visible.
    func testFallbackFramingLeavesTheSkeletonInItsSetupPose() async throws {
        let backend = try XCTUnwrap(backends().last)
        let asset = try await Spine43Backend.loadAsset(atlasURL: backend.atlas, skeletonURL: backend.skeleton)
        let setup = asset.makeScene()
        let setupHip = try XCTUnwrap(setup.bone(named: "hip")).localPosition
        setup.play(backend.animation, track: 0, loop: true)
        setup.poseWorldTransforms()
        XCTAssertNotEqual(try XCTUnwrap(setup.bone(named: "hip")).localPosition, setupHip, "run must move the hip")

        let runtime = try await backend.adapter.makeView(
            atlasURL: backend.atlas,
            skeletonURL: backend.skeleton,
            placement: SpinePlacement(),
            viewportSize: Self.viewport,
            animation: backend.animation,
            showsPointerMarker: false,
            debugOverlayEnabled: false,
            interaction: nil,
            backgroundAtlasURL: nil
        )
        let scene = try XCTUnwrap(XCTUnwrap(metalView(in: runtime.view)).controller as? any SpineRigScene)
        XCTAssertEqual(try XCTUnwrap(scene.bone(named: "hip")).localPosition, setupHip)
    }

    /// A profile whose rigs have no exact collider still names its first rig's bone as the drag target.
    func testProfileWithoutExactCollidersFallsBackToTheFirstRigBone() async throws {
        let scene = try await lobbyScene()
        var rigs = scene.profile.dragRigs
        for index in rigs.indices { rigs[index].boxCollider.x = 0 }
        let profile = LobbyInteractionProfile(
            dragRigs: rigs,
            clips: scene.profile.clips,
            sceneLayout: scene.profile.sceneLayout
        )
        XCTAssertNil(profile.preferredDragRig)
        let backend = try XCTUnwrap(backends().first)
        let runtime = try await backend.adapter.makeView(
            atlasURL: backend.atlas,
            skeletonURL: backend.skeleton,
            placement: SpinePlacement(),
            viewportSize: Self.viewport,
            animation: "",
            showsPointerMarker: false,
            debugOverlayEnabled: false,
            interaction: profile.converted(),
            backgroundAtlasURL: nil
        )
        XCTAssertEqual(runtime.metadata.interactionTargetBone, rigs.first?.bone)
    }

    // MARK: Harness

    private struct Backend {
        var adapter: any SpineRuntimeAdapter
        var skeleton: URL
        var atlas: URL
        var animation: String
    }

    private func backends() throws -> [Backend] {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton42 = environment["SPINE42_SKELETON"], let atlas42 = environment["SPINE42_ATLAS"],
              let animation42 = environment["SPINE42_ANIMATION"],
              let skeleton43 = environment["SPINE43_SKELETON"], let atlas43 = environment["SPINE43_ATLAS"],
              let animation43 = environment["SPINE43_ANIMATION"]
        else {
            throw XCTSkip("Set SPINE42_* and SPINE43_* SKELETON, ATLAS and ANIMATION.")
        }
        return [
            Backend(
                adapter: Spine42RuntimeAdapter(),
                skeleton: URL(fileURLWithPath: skeleton42),
                atlas: URL(fileURLWithPath: atlas42),
                animation: animation42
            ),
            Backend(
                adapter: Spine43RuntimeAdapter(),
                skeleton: URL(fileURLWithPath: skeleton43),
                atlas: URL(fileURLWithPath: atlas43),
                animation: animation43
            )
        ]
    }

    private func metalView(in view: NSView) -> SpineMetalView? {
        if let found = view as? SpineMetalView { return found }
        return view.subviews.lazy.compactMap { self.metalView(in: $0) }.first
    }

    private func overlay(in view: NSView) -> SpinePointerOverlayView? {
        if let found = view as? SpinePointerOverlayView { return found }
        return view.subviews.lazy.compactMap { self.overlay(in: $0) }.first
    }

    /// A 4.2 character with its lobby profile, driven frame by frame without a window.
    @MainActor
    private struct LobbyScene {
        var runtime: SpineRuntimeView
        var profile: LobbyInteractionProfile
        var driver: SpineFrameDriver
        var host: SpineInteractionHostView
        var overlay: SpinePointerOverlayView

        var label: String { overlay.touchResult?.detail ?? "" }

        func runFrames(_ count: Int) {
            for _ in 0 ..< count {
                driver.prepareFrame(delta: 1 / 60, viewSize: SpineAdapterBehaviorTests.viewport)
                driver.finishFrame()
            }
        }

        /// `point` is in skeleton coordinates.
        func movePointer(to point: CGPoint?, pressed: Bool) {
            host.onPointerMove?(point.map { driver.viewPoint(fromSkeleton: $0) }, pressed)
        }

        func pointInside(_ rig: LobbyInteractionProfile.DragRig) -> CGPoint? {
            let corners = rig.colliderCornersInSkeletonLocal()
            guard corners.count == 4 else { return nil }
            return CGPoint(
                x: corners.map(\.x).reduce(0, +) / 4,
                y: corners.map(\.y).reduce(0, +) / 4
            )
        }
    }

    private func lobbyScene() async throws -> LobbyScene {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"] else {
            throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS to a lobby export folder.")
        }
        let skeletonURL = URL(fileURLWithPath: skeleton)
        let profile: LobbyInteractionProfile
        do {
            profile = try LobbyInteractionProfile.load(from: skeletonURL.deletingLastPathComponent())
        } catch {
            throw XCTSkip("No interaction profile beside \(skeleton).")
        }
        let runtime = try await Spine42RuntimeAdapter().makeView(
            atlasURL: URL(fileURLWithPath: atlas),
            skeletonURL: skeletonURL,
            placement: SpinePlacement(),
            viewportSize: Self.viewport,
            animation: "",
            showsPointerMarker: false,
            debugOverlayEnabled: false,
            interaction: profile.converted(),
            backgroundAtlasURL: nil
        )
        let view = try XCTUnwrap(metalView(in: runtime.view))
        return try LobbyScene(
            runtime: runtime,
            profile: profile,
            driver: view.controller,
            host: XCTUnwrap(runtime.view as? SpineInteractionHostView),
            overlay: XCTUnwrap(overlay(in: runtime.view))
        )
    }
}
