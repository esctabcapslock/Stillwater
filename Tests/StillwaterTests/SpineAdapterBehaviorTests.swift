@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// Pins what both runtime adapters do with a character, through the same seams the app uses: the view they return,
/// its pointer callback, the frame driver and the debug label. Paths come from `SPINE42_SKELETON`/`SPINE42_ATLAS`
/// (a folder with a `.stillwater.json` beside the skeleton) and `SPINE43_SKELETON`/`SPINE43_ATLAS`;
/// tests skip without them.
@MainActor
final class SpineAdapterBehaviorTests: XCTestCase {
    private static let viewport = CGSize(width: 1280, height: 800)

    func testLabelFollowsHoverPressAndRelease() async throws {
        let scene = try await loadedCharacter()
        let target = try XCTUnwrap(scene.firstAreaWithPlayEvents())
        let point = try XCTUnwrap(scene.center(of: target))

        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · none"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(1)
        XCTAssertTrue(scene.label.hasPrefix("Hover · \(target.id)"), scene.label)

        scene.movePointer(to: point, pressed: true)
        scene.runFrames(1)
        XCTAssertTrue(scene.label.hasPrefix("Selected · \(target.id)"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · "), scene.label)

        scene.movePointer(to: nil, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.hasPrefix("Hover · none"), scene.label)
    }

    func testHoldingAnAreaPlaysItsPressClipAndReleasingPlaysTheReleaseClip() async throws {
        let scene = try await loadedCharacter()
        let target = try XCTUnwrap(scene.firstAreaWithPlayEvents())
        let point = try XCTUnwrap(scene.center(of: target))
        let press = try XCTUnwrap(scene.playAction(of: target, on: .press))
        let release = try XCTUnwrap(scene.playAction(of: target, on: .release))
        scene.runFrames(2)
        XCTAssertFalse(scene.label.contains("T\(press.track) \(press.clip)"), scene.label)

        scene.movePointer(to: point, pressed: true)
        scene.runFrames(1)
        try await Task.sleep(nanoseconds: UInt64((target.holdDelay + 0.05) * 1_000_000_000))
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(press.track) \(press.clip)"), scene.label)

        scene.movePointer(to: point, pressed: false)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(release.track) \(release.clip)"), scene.label)
    }

    func testFileStartsItsStartActionsOnTheFirstFrame() async throws {
        let scene = try await loadedCharacter()
        guard case let .play(first)? = scene.profile.start.first?.kind else { return XCTFail("no start play") }
        XCTAssertEqual(scene.runtime.metadata.defaultAnimation, scene.profile.defaultAnimationName)
        scene.runFrames(2)
        XCTAssertTrue(scene.label.contains("T\(first.track) \(first.clip)"), scene.label)
    }

    func testFileSetsTheTargetBone() async throws {
        let scene = try await loadedCharacter()
        XCTAssertEqual(scene.runtime.metadata.interactionTargetBone, scene.profile.targetBone)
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
        let availableBackends = try backends()
        let backend = try XCTUnwrap(availableBackends.last)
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

    /// A 4.2 character with its interaction file, driven frame by frame without a window.
    @MainActor
    private struct LoadedCharacter {
        var runtime: SpineRuntimeView
        var profile: StillwaterInteraction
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

        /// The first area that has a `play` action on press and on release.
        func firstAreaWithPlayEvents() -> Interaction? {
            profile.interactions.first {
                $0.area != nil && playAction(of: $0, on: .press) != nil && playAction(of: $0, on: .release) != nil
            }
        }

        func playAction(of interaction: Interaction, on trigger: InteractionTrigger) -> PlayAction? {
            for event in interaction.events where event.type == trigger {
                if case let .play(play) = event.action.kind { return play }
            }
            return nil
        }

        func center(of interaction: Interaction) -> CGPoint? {
            guard let polygon = interaction.area?.polygon, !polygon.isEmpty else { return nil }
            let count = Double(polygon.count)
            return CGPoint(x: polygon.map(\.x).reduce(0, +) / count, y: polygon.map(\.y).reduce(0, +) / count)
        }
    }

    private func loadedCharacter() async throws -> LoadedCharacter {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"] else {
            throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS to a skeleton with a .stillwater.json.")
        }
        let skeletonURL = URL(fileURLWithPath: skeleton)
        let profile: StillwaterInteraction
        do {
            profile = try StillwaterInteraction.load(from: StillwaterInteraction.fileURL(besides: skeletonURL))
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
            interaction: profile,
            backgroundAtlasURL: nil
        )
        let view = try XCTUnwrap(metalView(in: runtime.view))
        return try LoadedCharacter(
            runtime: runtime,
            profile: profile,
            driver: view.controller,
            host: XCTUnwrap(runtime.view as? SpineInteractionHostView),
            overlay: XCTUnwrap(overlay(in: runtime.view))
        )
    }
}
