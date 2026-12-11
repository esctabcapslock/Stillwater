import Metal
@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// Every display gets its own view of a character, but the files and page textures are loaded once. These tests
/// check that views built from one set of assets share its textures, keep their own pose, pointer state and camera,
/// and that a replaced set of windows is freed at once. Uses `SPINE42_SKELETON` and `SPINE42_ATLAS`, a skeleton
/// that has a `.stillwater.json`; tests skip without them.
@MainActor
final class SpineSharedAssetTests: XCTestCase {
    private struct Files {
        var skeleton: URL
        var atlas: URL
        var profile: StillwaterInteraction
    }

    private struct Built {
        var runtime: SpineRuntimeView
        var host: SpineInteractionHostView
        var metal: SpineMetalView
    }

    private static let mebibyte = 1_048_576.0

    private func files() throws -> Files {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"],
              let profile = try? StillwaterInteraction.load(
                  from: StillwaterInteraction.fileURL(besides: URL(fileURLWithPath: skeleton))
              )
        else { throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS to a skeleton with a .stillwater.json.") }
        return Files(skeleton: URL(fileURLWithPath: skeleton), atlas: URL(fileURLWithPath: atlas), profile: profile)
    }

    private func build(
        _ assets: SpineRuntimeAssets,
        files: Files,
        viewport: CGSize
    ) throws -> Built {
        let runtime = try Spine42RuntimeAdapter().makeView(
            assets: assets,
            skeletonURL: files.skeleton,
            placement: SpinePlacement(),
            viewportSize: viewport,
            animation: "",
            showsPointerMarker: false,
            debugOverlayEnabled: false,
            interaction: files.profile,
            audio: nil
        )
        let host = try XCTUnwrap(runtime.view as? SpineInteractionHostView)
        return try Built(runtime: runtime, host: host, metal: XCTUnwrap(metalView(in: host)))
    }

    private func metalView(in view: NSView) -> SpineMetalView? {
        (view as? SpineMetalView) ?? view.subviews.lazy.compactMap { self.metalView(in: $0) }.first
    }

    private func overlay(in view: NSView) -> SpinePointerOverlayView? {
        (view as? SpinePointerOverlayView) ?? view.subviews.lazy.compactMap { self.overlay(in: $0) }.first
    }

    private func frames(_ count: Int, of built: Built, viewport: CGSize) {
        for _ in 0 ..< count {
            built.metal.controller.prepareFrame(delta: 1 / 60, viewSize: viewport)
            built.metal.controller.finishFrame()
        }
    }

    private func gpuMiB() -> Double {
        Double(MTLCreateSystemDefaultDevice()?.currentAllocatedSize ?? 0) / Self.mebibyte
    }

    func testViewsFromOneAssetShareTexturesButKeepTheirOwnState() async throws {
        let files = try files()
        let adapter = Spine42RuntimeAdapter()
        let baseline = gpuMiB()
        let assets = try await adapter.loadAssets(
            atlasURL: files.atlas, skeletonURL: files.skeleton, interaction: files.profile, backgroundAtlasURL: nil
        )
        let loaded = gpuMiB()
        let wide = CGSize(width: 1600, height: 900)
        let tall = CGSize(width: 900, height: 1200)
        let first = try build(assets, files: files, viewport: wide)
        let second = try build(assets, files: files, viewport: tall)
        let afterViews = gpuMiB()

        XCTAssertGreaterThan(loaded - baseline, 8, "the assets hold the page textures")
        XCTAssertLessThan(afterViews - loaded, 4, "views add no page textures of their own")
        let firstPages = first.metal.controller.frameSource.pageTextures
        let secondPages = second.metal.controller.frameSource.pageTextures
        XCTAssertFalse(firstPages.isEmpty)
        XCTAssertEqual(firstPages.count, secondPages.count)
        for (left, right) in zip(firstPages, secondPages) { XCTAssertTrue(left === right) }

        XCTAssertFalse(first.metal.controller === second.metal.controller)
        let firstRegion = first.metal.visibleRegion
        let secondRegion = second.metal.visibleRegion
        XCTAssertEqual(firstRegion.width / firstRegion.height, wide.width / wide.height, accuracy: 0.001)
        XCTAssertEqual(secondRegion.width / secondRegion.height, tall.width / tall.height, accuracy: 0.001)

        // Time and pointer state belong to one view only.
        frames(30, of: first, viewport: wide)
        frames(1, of: second, viewport: tall)
        let firstTime = try XCTUnwrap(first.host.playback?.position()).time
        let secondTime = try XCTUnwrap(second.host.playback?.position()).time
        XCTAssertGreaterThan(firstTime, secondTime + 0.2)
        let area = try XCTUnwrap(files.profile.interactions.compactMap(\.area).first)
        let count = Double(area.polygon.count)
        let center = CGPoint(
            x: area.polygon.map(\.x).reduce(0, +) / count,
            y: area.polygon.map(\.y).reduce(0, +) / count
        )
        first.host.onPointerMove?(first.metal.controller.viewPoint(fromSkeleton: center), true)
        frames(2, of: first, viewport: wide)
        frames(2, of: second, viewport: tall)
        let firstLabel = try XCTUnwrap(overlay(in: first.host)?.touchResult?.detail)
        let secondLabel = try XCTUnwrap(overlay(in: second.host)?.touchResult?.detail)
        XCTAssertTrue(firstLabel.hasPrefix("Selected"), firstLabel)
        XCTAssertTrue(secondLabel.hasPrefix("Hover · none"), secondLabel)
    }

    /// Replacing the windows, as a page-by-page upscale does for every finished page, frees the old ones at once.
    func testReplacedWindowsAreFreedAfterTheNewOnesHaveDrawn() async throws {
        let files = try files()
        guard !NSScreen.screens.isEmpty else { throw XCTSkip("No display.") }
        let manager = DesktopWallpaperManager()
        let request = DesktopWallpaperManager.SpineWindowRequest(
            adapter: Spine42RuntimeAdapter(),
            skeletonURL: files.skeleton,
            placement: SpinePlacement(),
            animation: "",
            interaction: files.profile,
            requestID: UUID()
        )
        manager.pendingSpineLoadID = request.requestID
        let baseline = gpuMiB()
        var oldHosts: [WeakObject] = []
        do {
            let madeFirst = try await manager.makeSpineWindows(request, atlasURL: files.atlas)
            let first = try XCTUnwrap(madeFirst)
            oldHosts = first.values.flatMap { window -> [WeakObject] in
                guard let host = window.contentView, let metal = metalView(in: host) else { return [] }
                return [WeakObject(host), WeakObject(metal), WeakObject(metal.controller)]
            }
            manager.windows = first
        }
        XCTAssertFalse(oldHosts.isEmpty)
        var withBoth = 0.0
        do {
            let madeSecond = try await manager.makeSpineWindows(request, atlasURL: files.atlas)
            let second = try XCTUnwrap(madeSecond)
            for window in second.values {
                let host = try XCTUnwrap(window.contentView)
                let metal = try XCTUnwrap(metalView(in: host))
                metal.controller.prepareFrame(delta: 1 / 60, viewSize: CGSize(width: 800, height: 600))
                metal.controller.finishFrame()
            }
            withBoth = gpuMiB() - baseline
            // What `installSpineWindows` does after ordering the new windows front, without showing them.
            DesktopWallpaperManager.closeWhenDrawn(
                previous: Array(manager.windows.values),
                replacement: Array(second.values)
            )
            manager.windows = second
        }
        for _ in 0 ..< 20 {
            try await Task.sleep(nanoseconds: 20_000_000)
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        let withNew = gpuMiB() - baseline
        XCTAssertTrue(oldHosts.allSatisfy { $0.object == nil }, "the old windows' views are still alive")
        XCTAssertLessThan(withNew, withBoth * 0.75, "old textures were not released: \(withBoth) -> \(withNew) MiB")
        manager.closeAll()
    }

    private struct WeakObject {
        weak var object: AnyObject?

        init(_ object: AnyObject) {
            self.object = object
        }
    }
}
