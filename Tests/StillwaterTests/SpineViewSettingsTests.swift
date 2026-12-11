@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// Builds the character view through each runtime adapter and checks that both versions apply the same
/// anti-aliasing and frame rate settings. Export paths come from `SPINE42_SKELETON`, `SPINE42_ATLAS`,
/// `SPINE43_SKELETON` and `SPINE43_ATLAS`; the test skips without them.
@MainActor
final class SpineViewSettingsTests: XCTestCase {
    private let frameRate = 24

    func testBothRuntimeVersionsApplyTheViewSettings() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton42 = environment["SPINE42_SKELETON"], let atlas42 = environment["SPINE42_ATLAS"],
              let skeleton43 = environment["SPINE43_SKELETON"], let atlas43 = environment["SPINE43_ATLAS"]
        else {
            throw XCTSkip("Set SPINE42_SKELETON, SPINE42_ATLAS, SPINE43_SKELETON and SPINE43_ATLAS.")
        }
        let defaults = UserDefaults.standard
        let savedAntialiasing = defaults.object(forKey: SpineRenderingSettings.antialiasingKey)
        let savedFrameRate = defaults.object(forKey: SpineRenderingSettings.frameRateKey)
        defer {
            defaults.set(savedAntialiasing, forKey: SpineRenderingSettings.antialiasingKey)
            defaults.set(savedFrameRate, forKey: SpineRenderingSettings.frameRateKey)
        }
        // Values that differ from the view defaults (one sample, 60 fps), so a missed setting shows.
        defaults.set(true, forKey: SpineRenderingSettings.antialiasingKey)
        defaults.set(frameRate, forKey: SpineRenderingSettings.frameRateKey)
        let expectedSamples = SpineRenderingSettings.sampleCount()
        XCTAssertGreaterThan(expectedSamples, 1)

        let cases = [
            Case(adapter: Spine42RuntimeAdapter(), skeleton: skeleton42, atlas: atlas42),
            Case(adapter: Spine43RuntimeAdapter(), skeleton: skeleton43, atlas: atlas43)
        ]
        for item in cases {
            let runtime = try await item.adapter.makeView(
                atlasURL: URL(fileURLWithPath: item.atlas),
                skeletonURL: URL(fileURLWithPath: item.skeleton),
                placement: SpinePlacement(),
                viewportSize: CGSize(width: 1280, height: 800),
                animation: "",
                showsPointerMarker: false,
                debugOverlayEnabled: false,
                lobbyProfile: nil,
                backgroundAtlasURL: nil
            )
            let views = spineViews(in: runtime.view)
            XCTAssertEqual(views.count, 1, item.adapter.runtimeVersion)
            for view in views {
                XCTAssertEqual(view.sampleCount, expectedSamples, item.adapter.runtimeVersion)
                XCTAssertEqual(view.preferredFramesPerSecond, frameRate, item.adapter.runtimeVersion)
                XCTAssertFalse(view.framebufferOnly, item.adapter.runtimeVersion)
            }
        }
    }

    private struct Case {
        var adapter: any SpineRuntimeAdapter
        var skeleton: String
        var atlas: String
    }

    private func spineViews(in view: NSView) -> [SpineMetalView] {
        if let spineView = view as? SpineMetalView { return [spineView] }
        return view.subviews.flatMap { spineViews(in: $0) }
    }
}
