@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// A view built by an adapter must be freed once nothing outside holds it, or every closed wallpaper window
/// would keep its page textures alive. Paths come from `SPINE42_SKELETON`/`SPINE42_ATLAS` (a skeleton with a
/// `.stillwater.json`, so the interaction path is covered too) and `SPINE43_SKELETON`/`SPINE43_ATLAS`.
/// Tests skip without them.
@MainActor
final class SpineViewLifetimeTests: XCTestCase {
    private static let viewport = CGSize(width: 1280, height: 800)

    private struct Probe {
        weak var host: NSView?
        weak var metalView: AnyObject?
        weak var driver: AnyObject?
    }

    private struct Case {
        var name: String
        var adapter: any SpineRuntimeAdapter
        var skeleton: String
        var atlas: String
    }

    func testPlainViewsAreFreedForBothVersions() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton42 = environment["SPINE42_SKELETON"], let atlas42 = environment["SPINE42_ATLAS"],
              let skeleton43 = environment["SPINE43_SKELETON"], let atlas43 = environment["SPINE43_ATLAS"]
        else { throw XCTSkip("Set SPINE42_* and SPINE43_* SKELETON and ATLAS.") }
        let cases = [
            Case(name: "4.2", adapter: Spine42RuntimeAdapter(), skeleton: skeleton42, atlas: atlas42),
            Case(name: "4.3", adapter: Spine43RuntimeAdapter(), skeleton: skeleton43, atlas: atlas43)
        ]
        for item in cases {
            let probe = try await buildAndDrop(item.adapter, skeleton: item.skeleton, atlas: item.atlas, profile: nil)
            await drain()
            XCTAssertNil(probe.host, "\(item.name) host view")
            XCTAssertNil(probe.metalView, "\(item.name) Metal view")
            XCTAssertNil(probe.driver, "\(item.name) frame driver")
        }
    }

    func testProfileViewsAreFreedAfterPointerInteraction() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"],
              let profile = try? StillwaterInteraction.load(
                  from: StillwaterInteraction.fileURL(besides: URL(fileURLWithPath: skeleton))
              )
        else { throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS to a skeleton with a .stillwater.json.") }
        let probe = try await buildAndDrop(Spine42RuntimeAdapter(), skeleton: skeleton, atlas: atlas, profile: profile)
        await drain()
        XCTAssertNil(probe.host, "host view")
        XCTAssertNil(probe.metalView, "Metal view")
        XCTAssertNil(probe.driver, "frame driver")
    }

    /// Builds a view, runs frames and pointer events through it, then lets every strong reference go.
    private func buildAndDrop(
        _ adapter: any SpineRuntimeAdapter,
        skeleton: String,
        atlas: String,
        profile: StillwaterInteraction?
    ) async throws -> Probe {
        let runtime = try await adapter.makeView(
            atlasURL: URL(fileURLWithPath: atlas),
            skeletonURL: URL(fileURLWithPath: skeleton),
            placement: SpinePlacement(),
            viewportSize: Self.viewport,
            animation: "",
            showsPointerMarker: true,
            debugOverlayEnabled: true,
            interaction: profile,
            backgroundAtlasURL: nil
        )
        let host = try XCTUnwrap(runtime.view as? SpineInteractionHostView)
        let metal = try XCTUnwrap(metalView(in: host))
        for index in 0 ..< 3 {
            metal.controller.prepareFrame(delta: 1 / 60, viewSize: Self.viewport)
            metal.controller.finishFrame()
            host.onPointerMove?(CGPoint(x: 600 + index, y: 400), index == 1)
        }
        return Probe(host: host, metalView: metal, driver: metal.controller)
    }

    private func metalView(in view: NSView) -> SpineMetalView? {
        (view as? SpineMetalView) ?? view.subviews.lazy.compactMap { self.metalView(in: $0) }.first
    }

    private func drain() async {
        for _ in 0 ..< 20 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }
}
