import Foundation
@testable import Stillwater
import XCTest

private final class FakePreferences: AerialPreferences {
    var path: String?
    var calls = 0

    func setCatalogOverride(_ path: String?) {
        self.path = path
        calls += 1
    }
}

final class LockScreenAerialStoreTests: XCTestCase {
    private var root: URL!
    private var staging: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        root = base.appendingPathComponent("wallpaper")
        staging = base.appendingPathComponent("staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let paths = LockScreenPaths(root: root)
        try FileManager.default.createDirectory(
            at: paths.appleCatalog.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let apple: [String: Any] = [
            "version": 1,
            "assets": [["id": "APPLE-1", "categories": ["dynamic-aerials"]]],
            "categories": [["id": "dynamic-aerials", "subcategories": [[String: Any]]()]]
        ]
        try JSONSerialization.data(withJSONObject: apple).write(to: paths.appleCatalog)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func makeStore(
        _ preferences: FakePreferences, restarts: @escaping () -> Void = {}
    ) -> LockScreenAerialStore {
        LockScreenAerialStore(paths: LockScreenPaths(root: root), preferences: preferences, restartAgents: restarts)
    }

    private func stage(_ name: String, contents: String) throws -> URL {
        let url = staging.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testInstallRegistersEntryNextToAppleAssets() throws {
        let preferences = FakePreferences()
        var restarts = 0
        let store = makeStore(preferences) { restarts += 1 }
        let entry = LockScreenEntry(id: "AAAA", name: "Clip")
        try store.install(
            entry: entry, video: stage("v.mov", contents: "video"), thumbnail: stage("t.png", contents: "png")
        )

        let paths = store.paths
        XCTAssertEqual(try String(contentsOf: paths.video(id: "AAAA")), "video")
        XCTAssertEqual(try String(contentsOf: paths.thumbnail(id: "AAAA")), "png")
        XCTAssertEqual(preferences.path, paths.customCatalog.path)
        XCTAssertEqual(restarts, 1)
        XCTAssertEqual(store.installedIDs(), ["AAAA"])

        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.customCatalog)) as? [String: Any]
        let assets = try XCTUnwrap(catalog?["assets"] as? [[String: Any]])
        XCTAssertEqual(assets.compactMap { $0["id"] as? String }, ["APPLE-1", "AAAA"])
        let ours = try XCTUnwrap(assets.last)
        XCTAssertEqual(ours["url-4K-SDR-240FPS"] as? String, paths.video(id: "AAAA").absoluteString)
        let categories = try XCTUnwrap(catalog?["categories"] as? [[String: Any]])
        XCTAssertEqual(categories.compactMap { $0["id"] as? String }, ["dynamic-aerials", LockScreenCatalog.categoryID])
        XCTAssertEqual(catalog?["version"] as? Int, 1, "Unknown keys of the system catalog are kept")
    }

    func testInstallingAnotherEntryReplacesThePreviousOne() throws {
        let store = makeStore(FakePreferences())
        try store.install(
            entry: LockScreenEntry(id: "AAAA", name: "One"),
            video: stage("v1.mov", contents: "1"), thumbnail: stage("t1.png", contents: "1")
        )
        try store.install(
            entry: LockScreenEntry(id: "BBBB", name: "Two"),
            video: stage("v2.mov", contents: "2"), thumbnail: stage("t2.png", contents: "2")
        )
        XCTAssertEqual(store.installedIDs(), ["BBBB"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.video(id: "AAAA").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.paths.video(id: "BBBB").path))
    }

    func testRemoveAllRestoresTheSystemCatalogSetting() throws {
        let preferences = FakePreferences()
        let store = makeStore(preferences)
        try store.install(
            entry: LockScreenEntry(id: "AAAA", name: "One"),
            video: stage("v.mov", contents: "1"), thumbnail: stage("t.png", contents: "1")
        )
        store.removeAll()
        XCTAssertNil(preferences.path)
        XCTAssertEqual(store.installedIDs(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.video(id: "AAAA").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.paths.customDirectory.path))
        let apple = try Data(contentsOf: store.paths.appleCatalog)
        let text = try XCTUnwrap(String(bytes: apple, encoding: .utf8))
        XCTAssertFalse(text.contains(LockScreenCatalog.categoryID), "The system catalog is never modified")
    }

    func testRemoveAllWithNothingInstalledDoesNotRestartTheAgents() {
        var restarts = 0
        makeStore(FakePreferences()) { restarts += 1 }.removeAll()
        XCTAssertEqual(restarts, 0)
    }

    func testInstallFailsWithoutTheSystemCatalog() throws {
        let store = makeStore(FakePreferences())
        try FileManager.default.removeItem(at: store.paths.appleCatalog)
        XCTAssertThrowsError(try store.install(
            entry: LockScreenEntry(id: "AAAA", name: "One"),
            video: stage("v.mov", contents: "1"), thumbnail: stage("t.png", contents: "1")
        ))
    }
}
