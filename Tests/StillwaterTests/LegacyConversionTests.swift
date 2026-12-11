@testable import Stillwater
import XCTest

/// Compares the interaction file made from the exported lobby data with the data it came from. The samples are
/// local files, so the test skips when there are none.
final class LegacyConversionTests: XCTestCase {
    private func sampleFolders() throws -> [URL] {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("data/legacy")
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        )) ?? []
        let usable = folders.filter { (try? LobbyInteractionProfile.load(from: $0)) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if usable.isEmpty { throw XCTSkip("No exported interaction samples in ./data") }
        return usable
    }

    func testConvertedFileMatchesTheExportedData() throws {
        for folder in try sampleFolders() {
            let name = folder.lastPathComponent
            let profile = try LobbyInteractionProfile.load(from: folder)
            let converted = profile.converted()

            XCTAssertEqual(converted.defaultAnimationName, profile.defaultAnimationName, name)
            XCTAssertEqual(converted.idleAnimationName, profile.idleAnimationName, name)
            XCTAssertEqual(converted.targetBone, (profile.preferredDragRig ?? profile.dragRigs.first)?.bone, name)
            let viewports = [(2056, 1000), (1920, 1080), (1333, 1000)].map { CGSize(width: $0.0, height: $0.1) }
            for size in viewports {
                let expected = profile.sceneCameraBounds(viewportSize: size)
                let actual = converted.cameraBounds(viewportSize: size)
                XCTAssertEqual(actual == nil, expected == nil, name)
                if let expected, let actual {
                    XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.001, name)
                    XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.001, name)
                    XCTAssertEqual(actual.width, expected.width, accuracy: 0.001, name)
                    XCTAssertEqual(actual.height, expected.height, accuracy: 0.001, name)
                }
            }

            // Every drag keeps its collider, in the same order, and answers hit tests the same way.
            let drags = converted.interactions.filter { interaction in
                interaction.events.contains { $0.type == .drag }
            }
            let rigs = profile.hitPriorityRigs
            XCTAssertEqual(drags.count, rigs.count, name)
            for (interaction, rig) in zip(drags, rigs) {
                let area = try XCTUnwrap(interaction.area, name)
                XCTAssertEqual(area.depth, rig.uiWidget?.depth ?? 0, name)
                XCTAssertEqual(interaction.holdDelay, rig.triggerDelay, name)
                let corners = rig.colliderCornersInSkeletonLocal()
                let xs = corners.map(\.x), ys = corners.map(\.y)
                let (minX, maxX, minY, maxY) = (xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
                for column in -2 ... 12 {
                    for row in -2 ... 12 {
                        let point = CGPoint(
                            x: minX + (maxX - minX) * CGFloat(column) / 10,
                            y: minY + (maxY - minY) * CGFloat(row) / 10
                        )
                        XCTAssertEqual(area.contains(point), rig.containsCollider(pointerInSkeletonLocal: point), name)
                    }
                }
            }

            let again = try StillwaterInteraction.decode(converted.encoded())
            XCTAssertEqual(again.interactions, converted.interactions, name)
            XCTAssertEqual(again.start, converted.start, name)
            XCTAssertEqual(again.scene, converted.scene, name)
        }
    }

    func testPressAndReleaseClipsAreCarriedOver() throws {
        for folder in try sampleFolders() {
            let profile = try LobbyInteractionProfile.load(from: folder)
            let converted = profile.converted()
            for rig in profile.hitPriorityRigs {
                guard let interaction = converted.interactions.first(where: { $0.events.contains {
                    if case let .follow(follow) = $0.action.kind { follow.bone == rig.bone } else { false }
                } }) else { continue }
                func clip(_ type: InteractionTrigger) -> String? {
                    interaction.events.first { $0.type == type }.flatMap {
                        if case let .play(play) = $0.action.kind { play.clip } else { nil }
                    }
                }
                XCTAssertEqual(clip(.press), profile.clip(for: rig.ingClipRef)?.clipName, folder.lastPathComponent)
                XCTAssertEqual(clip(.release), profile.clip(for: rig.endClipRef)?.clipName, folder.lastPathComponent)
            }
        }
    }

    func testTalkLinesBecomeOneLockedCycle() throws {
        for folder in try sampleFolders() {
            let profile = try LobbyInteractionProfile.load(from: folder)
            guard !profile.talkLines.isEmpty, !profile.bodyTouches.isEmpty else { continue }
            let converted = profile.converted()
            let cycles = converted.interactions.flatMap(\.events).compactMap { event -> (CycleAction, Bool)? in
                if case let .cycle(cycle) = event.action.kind { (cycle, event.action.lock) } else { nil }
            }
            XCTAssertFalse(cycles.isEmpty, folder.lastPathComponent)
            for (cycle, locked) in cycles {
                XCTAssertTrue(locked)
                XCTAssertEqual(cycle.group, "talk")
                let names = cycle.items.flatMap(\.actions).compactMap { item -> String? in
                    if case let .play(play) = item.kind { play.clip } else { nil }
                }
                XCTAssertEqual(names, profile.talkLines.map(\.lead.clipName), folder.lastPathComponent)
            }
        }
    }
}
