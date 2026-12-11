@testable import Stillwater
import XCTest

final class InteractionFileTests: XCTestCase {
    private let example = """
    {
      "format": "stillwater-bone-interaction", "version": 1,
      "scene": { "camera": { "centerX": 10, "centerY": -20, "height": 1440 },
                 "aspectScale": { "wide": 1.0, "narrow": 1.15 }, "background": "hero_bg" },
      "targetBone": "Head",
      "start": [ { "do": "play", "clip": "Start", "queue": { "do": "play", "clip": "Idle", "loop": true } } ],
      "interactions": [
        { "id": "head", "holdDelay": 0.1,
          "area": { "polygon": [[-60,-40],[60,-40],[60,40],[-60,40]], "depth": 3 },
          "events": [
            { "type": "press", "do": "play", "clip": "Pat", "track": 1, "alongside": ["PatMouth"] },
            { "type": "drag", "do": "follow", "bone": "Head", "min": [-1,-1], "max": [1,1] },
            { "type": "release", "do": "play", "clip": "PatEnd", "track": 1, "releaseAfter": true }
          ] },
        { "id": "body",
          "area": { "polygon": [[0,0],[10,0],[10,10]], "depth": 1 },
          "events": [ { "type": "press", "do": "cycle", "lock": true, "group": "talk",
                        "items": [ { "do": "play", "clip": "Talk_01" }, { "do": "play", "clip": "Talk_02" } ] } ] }
      ]
    }
    """

    func testReadsTheDocumentedExample() throws {
        let file = try StillwaterInteraction.decode(Data(example.utf8))
        XCTAssertTrue(file.warnings.isEmpty, "\(file.warnings)")
        XCTAssertEqual(file.interactions.map(\.id), ["head", "body"])
        XCTAssertEqual(file.interactions[0].holdDelay, 0.1)
        XCTAssertEqual(file.defaultAnimationName, "Start")
        XCTAssertEqual(file.idleAnimationName, "Idle")
        guard case let .play(press) = file.interactions[0].events[0].action.kind else { return XCTFail("not a play") }
        // A bare name takes the settings of the action it is listed in.
        XCTAssertEqual(press.alongside, [PlayAction(clip: "PatMouth", track: 1)])
        guard case let .cycle(cycle) = file.interactions[1].events[0].action.kind else { return XCTFail("not a cycle") }
        XCTAssertTrue(file.interactions[1].events[0].action.lock)
        XCTAssertEqual(cycle.items.count, 2)
    }

    func testRoundTripKeepsEverything() throws {
        let file = try StillwaterInteraction.decode(Data(example.utf8))
        let again = try StillwaterInteraction.decode(file.encoded())
        XCTAssertEqual(again, file)
    }

    func testRejectsOtherFormatsAndVersions() {
        XCTAssertThrowsError(try StillwaterInteraction.decode(Data(#"{"version":1}"#.utf8)))
        XCTAssertThrowsError(try StillwaterInteraction.decode(
            Data(#"{"format":"stillwater-bone-interaction","version":2}"#.utf8)
        ))
    }

    func testSkipsUnusableEntriesWithWarnings() throws {
        let text = """
        { "format": "stillwater-bone-interaction", "version": 1,
          "interactions": [
            { "id": "bad", "area": { "polygon": [[0,0],[1,1]] } },
            { "id": "ok", "events": [
              { "type": "hover", "do": "play", "clip": "A" },
              { "type": "press", "do": "teleport" },
              { "type": "press", "do": "sound", "file": "../secret.wav" },
              { "type": "press", "do": "sound", "file": "/etc/passwd" },
              { "type": "press", "do": "play", "clip": "Fine" } ] } ] }
        """
        let file = try StillwaterInteraction.decode(Data(text.utf8))
        XCTAssertEqual(file.interactions.map(\.id), ["ok"])
        XCTAssertEqual(file.interactions[0].events.count, 1)
        XCTAssertEqual(file.warnings.count, 5, "\(file.warnings)")
    }

    func testDropsSoundsWhoseFileIsMissing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("here.wav"))
        let text = """
        { "format": "stillwater-bone-interaction", "version": 1,
          "interactions": [ { "id": "a", "events": [
            { "type": "press", "do": "sound", "file": "here.wav" },
            { "type": "press", "do": "sound", "file": "gone.wav" } ] } ] }
        """
        let url = folder.appendingPathComponent("x.stillwater.json")
        try Data(text.utf8).write(to: url)
        let file = try StillwaterInteraction.load(from: url)
        XCTAssertEqual(file.interactions[0].events.count, 1)
        XCTAssertEqual(file.warnings.count, 1)
    }

    func testCameraFollowsTheDisplayAspect() throws {
        let file = try StillwaterInteraction.decode(Data(example.utf8))
        let standard = try XCTUnwrap(file.cameraBounds(viewportSize: CGSize(width: 2056, height: 1000)))
        XCTAssertEqual(standard.height, 1440, accuracy: 0.5)
        XCTAssertEqual(standard.midX, 10, accuracy: 0.5)
        let narrow = try XCTUnwrap(file.cameraBounds(viewportSize: CGSize(width: 1333, height: 1000)))
        XCTAssertLessThan(narrow.height, standard.height)
    }

    func testAreaContainsPointsInsideOnly() {
        let area = InteractionArea(polygon: [
            InteractionPoint(x: 0, y: 0), InteractionPoint(x: 10, y: 0),
            InteractionPoint(x: 10, y: 10), InteractionPoint(x: 0, y: 10)
        ])
        XCTAssertTrue(area.contains(CGPoint(x: 5, y: 5)))
        XCTAssertFalse(area.contains(CGPoint(x: 15, y: 5)))
    }

    func testACycleItemIsOneActionOrSeveralThatRunTogether() throws {
        let text = """
        { "format": "stillwater-bone-interaction", "version": 1,
          "audioTypes": [ { "id": "music", "title": "Music", "volume": 0.5 }, { "id": "voice" } ],
          "start": [ { "do": "sound", "file": "bgm.ogg", "audioType": "music",
            "loop": { "transition": 0.2 }, "volume": 0.4 } ],
          "interactions": [ { "id": "body", "events": [
            { "type": "press", "do": "cycle", "lock": true, "items": [
              { "do": "play", "clip": "Single" },
              [ { "do": "play", "clip": "Talk_02_A" },
                { "do": "sound", "file": "a.ogg", "audioType": "voice", "delay": 0 },
                { "do": "sound", "file": "b.ogg", "audioType": "voice", "delay": 1.5 },
                { "do": "teleport" } ],
              [] ] } ] } ] }
        """
        let file = try StillwaterInteraction.decode(Data(text.utf8))
        guard case let .cycle(cycle) = file.interactions[0].events[0].action.kind else { return XCTFail("not a cycle") }
        XCTAssertEqual(cycle.items.map(\.actions.count), [1, 3, 0])
        guard case let .sound(second) = cycle.items[1].actions[2].kind else { return XCTFail("not a sound") }
        XCTAssertEqual(second.audioType, "voice")
        XCTAssertEqual(second.delay, 1.5)
        guard case let .sound(music) = file.start[0].kind else { return XCTFail("not a sound") }
        XCTAssertEqual(music.audioType, "music")
        XCTAssertEqual(music.loop, SoundLoop(transition: 0.2))
        XCTAssertEqual(music.volume, 0.4)
        XCTAssertEqual(file.warnings.count, 1, "\(file.warnings)")
        var clean = file
        clean.warnings = []
        XCTAssertEqual(try StillwaterInteraction.decode(file.encoded()), clean)
    }
}
