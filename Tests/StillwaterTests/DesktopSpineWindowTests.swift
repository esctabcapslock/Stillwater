@testable import Stillwater
import StillwaterSpineMetal
import XCTest

/// Uses `SPINE42_SKELETON` and `SPINE42_ATLAS`; skips without them or without a display.
@MainActor
final class DesktopSpineWindowTests: XCTestCase {
    private func metalView(in view: NSView) -> SpineMetalView? {
        (view as? SpineMetalView) ?? view.subviews.lazy.compactMap { self.metalView(in: $0) }.first
    }

    func testWindowStopsListeningForOcclusionChangesOnceClosed() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let skeleton = environment["SPINE42_SKELETON"], let atlas = environment["SPINE42_ATLAS"],
              let screen = NSScreen.screens.first
        else { throw XCTSkip("Set SPINE42_SKELETON and SPINE42_ATLAS, and run with a display.") }
        let runtime = try await Spine42RuntimeAdapter().makeView(
            atlasURL: URL(fileURLWithPath: atlas),
            skeletonURL: URL(fileURLWithPath: skeleton),
            placement: SpinePlacement(),
            viewportSize: screen.frame.size,
            animation: "",
            showsPointerMarker: false,
            debugOverlayEnabled: false,
            lobbyProfile: nil,
            backgroundAtlasURL: nil
        )
        let window = DesktopSpineWindow(screen: screen, content: runtime.view)
        let metal = try XCTUnwrap(metalView(in: runtime.view))
        let change = Notification(name: NSWindow.didChangeOcclusionStateNotification, object: window)

        // A window that is not visible pauses its view when the occlusion state changes.
        metal.isRunning = true
        NotificationCenter.default.post(change)
        XCTAssertFalse(metal.isRunning, "an open window reacts to occlusion changes")

        window.close()
        metal.isRunning = true
        NotificationCenter.default.post(change)
        XCTAssertTrue(metal.isRunning, "a closed window no longer reacts")
    }
}
