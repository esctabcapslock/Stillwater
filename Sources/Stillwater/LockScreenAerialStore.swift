import Foundation

/// Where the system wallpaper service keeps its aerial data. The root is a parameter so tests can use a
/// temporary folder instead of the real library.
struct LockScreenPaths {
    let root: URL

    static var system: LockScreenPaths {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LockScreenPaths(root: support.appendingPathComponent("com.apple.wallpaper", isDirectory: true))
    }

    var aerials: URL { root.appendingPathComponent("aerials", isDirectory: true) }
    var appleCatalog: URL { aerials.appendingPathComponent("manifest/entries.json") }
    var customDirectory: URL { aerials.appendingPathComponent("custom", isDirectory: true) }
    var customCatalog: URL { customDirectory.appendingPathComponent("entries.json") }
    var videos: URL { aerials.appendingPathComponent("videos", isDirectory: true) }
    var thumbnails: URL { aerials.appendingPathComponent("thumbnails", isDirectory: true) }

    func video(id: String) -> URL { videos.appendingPathComponent("\(id).mov") }
    func thumbnail(id: String) -> URL { thumbnails.appendingPathComponent("\(id).png") }
}

/// One video offered to the lock screen.
struct LockScreenEntry: Equatable {
    /// Upper-case UUID string; it names the video and poster files.
    let id: String
    let name: String
}

/// Builds the catalog that lists Stillwater's videos next to the system's own aerials.
enum LockScreenCatalog {
    static let categoryID = "5A6B7C10-0000-4C57-9E11-53544C4C5754"
    static let subcategoryID = "5A6B7C10-0001-4C57-9E11-53544C4C5754"
    static let categoryName = "Stillwater"

    enum Failure: LocalizedError {
        case unreadableCatalog

        var errorDescription: String? {
            "The system aerial catalog is missing or has an unexpected format."
        }
    }

    /// Returns `apple` with the Stillwater category and `entries` added. Entries from an earlier run are replaced.
    static func merged(apple: Data, entries: [LockScreenEntry], paths: LockScreenPaths) throws -> Data {
        guard var catalog = try JSONSerialization.jsonObject(with: apple) as? [String: Any],
              var assets = catalog["assets"] as? [[String: Any]],
              var categories = catalog["categories"] as? [[String: Any]]
        else { throw Failure.unreadableCatalog }

        assets.removeAll { isOurs($0) }
        categories.removeAll { ($0["id"] as? String) == categoryID }
        guard let first = entries.first else {
            catalog["assets"] = assets
            catalog["categories"] = categories
            return try serialize(catalog)
        }

        let preview = paths.thumbnail(id: first.id).absoluteString
        for (index, entry) in entries.enumerated() {
            assets.append([
                "id": entry.id,
                "accessibilityLabel": entry.name,
                "localizedNameKey": entry.name,
                "shotID": "STILLWATER_\(index)",
                "categories": [categoryID],
                "subcategories": [subcategoryID],
                "includeInShuffle": false,
                "showInTopLevel": true,
                "preferredOrder": index,
                "pointsOfInterest": [String: Any](),
                "previewImage": paths.thumbnail(id: entry.id).absoluteString,
                "url-4K-SDR-240FPS": paths.video(id: entry.id).absoluteString
            ])
        }
        categories.append([
            "id": categoryID,
            "localizedNameKey": categoryName,
            "localizedDescriptionKey": "Videos added with Stillwater.",
            "preferredOrder": 1000,
            "previewImage": preview,
            "representativeAssetID": first.id,
            "subcategories": [[
                "id": subcategoryID,
                "localizedNameKey": categoryName,
                "localizedDescriptionKey": "Videos added with Stillwater.",
                "preferredOrder": 0,
                "previewImage": preview,
                "representativeAssetID": first.id
            ] as [String: Any]]
        ])
        catalog["assets"] = assets
        catalog["categories"] = categories
        return try serialize(catalog)
    }

    /// The ids of Stillwater's assets in a catalog written by `merged`.
    static func entryIDs(in catalog: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: catalog) as? [String: Any],
              let assets = object["assets"] as? [[String: Any]]
        else { return [] }
        return assets.filter(isOurs).compactMap { $0["id"] as? String }
    }

    private static func isOurs(_ asset: [String: Any]) -> Bool {
        (asset["categories"] as? [String])?.contains(categoryID) == true
    }

    private static func serialize(_ catalog: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: catalog, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// The two hidden settings that make the wallpaper service read a local catalog instead of its downloaded one.
protocol AerialPreferences {
    /// Points the service at `path`, or restores the default catalog when `path` is nil.
    func setCatalogOverride(_ path: String?)
}

struct SystemAerialPreferences: AerialPreferences {
    private let domain = "com.apple.wallpaper.aerial" as CFString

    func setCatalogOverride(_ path: String?) {
        CFPreferencesSetAppValue("AerialManifestLocalPathOverride" as CFString, path as CFString?, domain)
        CFPreferencesSetAppValue(
            "AerialManifestForceLocal" as CFString, path == nil ? nil : kCFBooleanTrue, domain
        )
        CFPreferencesAppSynchronize(domain)
    }
}

/// Adds and removes Stillwater's videos in the system aerial library.
struct LockScreenAerialStore {
    var paths = LockScreenPaths.system
    var preferences: AerialPreferences = SystemAerialPreferences()
    /// Called after the catalog or a video changed so the wallpaper service reloads. Defaults to relaunching it.
    var restartAgents: () -> Void = Self.restartSystemAgents

    enum Failure: LocalizedError {
        case appleCatalogMissing

        var errorDescription: String? {
            "The system aerial catalog was not found. Open System Settings > Wallpaper once, then try again."
        }
    }

    /// The ids currently registered by Stillwater.
    func installedIDs() -> [String] {
        guard let data = try? Data(contentsOf: paths.customCatalog) else { return [] }
        return LockScreenCatalog.entryIDs(in: data)
    }

    /// Registers `entry`, moving the encoded `video` and `thumbnail` into the aerial library. Any other
    /// Stillwater video is removed first, so the library holds the active wallpaper only.
    func install(entry: LockScreenEntry, video: URL, thumbnail: URL) throws {
        guard let apple = try? Data(contentsOf: paths.appleCatalog) else { throw Failure.appleCatalogMissing }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: paths.videos, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.thumbnails, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: paths.customDirectory, withIntermediateDirectories: true)

        for id in installedIDs() where id != entry.id { deleteFiles(id: id) }
        try replace(paths.video(id: entry.id), with: video)
        try replace(paths.thumbnail(id: entry.id), with: thumbnail)

        let merged = try LockScreenCatalog.merged(apple: apple, entries: [entry], paths: paths)
        try merged.write(to: paths.customCatalog, options: .atomic)
        preferences.setCatalogOverride(paths.customCatalog.path)
        restartAgents()
    }

    /// Re-registers the entry that is already installed, for example after the system catalog was updated.
    /// Returns false when nothing is installed.
    @discardableResult
    func refresh() throws -> Bool {
        guard let id = installedIDs().first,
              let apple = try? Data(contentsOf: paths.appleCatalog),
              let name = installedName(id: id)
        else { return false }
        let merged = try LockScreenCatalog.merged(
            apple: apple, entries: [LockScreenEntry(id: id, name: name)], paths: paths
        )
        try merged.write(to: paths.customCatalog, options: .atomic)
        preferences.setCatalogOverride(paths.customCatalog.path)
        restartAgents()
        return true
    }

    /// Removes every Stillwater video and restores the system catalog setting.
    func removeAll() {
        let ids = installedIDs()
        for id in ids { deleteFiles(id: id) }
        try? FileManager.default.removeItem(at: paths.customCatalog)
        let remaining = (try? FileManager.default.contentsOfDirectory(atPath: paths.customDirectory.path)) ?? []
        if remaining.isEmpty { try? FileManager.default.removeItem(at: paths.customDirectory) }
        preferences.setCatalogOverride(nil)
        if !ids.isEmpty { restartAgents() }
    }

    private func installedName(id: String) -> String? {
        guard let data = try? Data(contentsOf: paths.customCatalog),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = object["assets"] as? [[String: Any]]
        else { return nil }
        return assets.first { ($0["id"] as? String) == id }?["accessibilityLabel"] as? String
    }

    private func deleteFiles(id: String) {
        try? FileManager.default.removeItem(at: paths.video(id: id))
        try? FileManager.default.removeItem(at: paths.thumbnail(id: id))
    }

    private func replace(_ destination: URL, with source: URL) throws {
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: source, to: destination)
    }

    /// The wallpaper processes are relaunched by launchd right after they exit.
    static func restartSystemAgents() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["WallpaperAgent", "WallpaperAerialsExtension"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
