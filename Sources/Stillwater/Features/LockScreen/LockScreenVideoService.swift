import Foundation

/// What the lock screen option is doing, for the settings window.
enum LockScreenStatus: Equatable {
    case off
    /// Encoding, with the finished fraction from 0 to 1 and a rough estimate of the seconds left.
    case preparing(Double, remaining: TimeInterval?)
    case ready(LockScreenVideoInfo)
    case waitingForUpscale
    case noWallpaper
    case failed(String)
}

/// Receives encoding progress from 0 to 1, possibly from a background thread.
typealias LockScreenProgress = @Sendable (Double) -> Void

/// What was registered for the lock screen.
struct LockScreenVideoInfo: Equatable {
    let fileSize: Int64
    let width: Int
    let height: Int
}

/// What becomes the lock screen video.
enum LockScreenContent {
    case video(URL)
    case spine(LockScreenSpineJob)
}

/// Keeps the system aerial library in step with the active video wallpaper: encodes the video once, registers it,
/// and removes it again when the option is turned off or the wallpaper changes.
actor LockScreenVideoService {
    struct Source {
        let id: UUID
        let title: String
        let content: LockScreenContent
    }

    private struct State: Codable {
        let id: String
        let fingerprint: String
        let width: Int
        let height: Int
    }

    /// Bump when the encoding settings change so cached encodes are rebuilt.
    private static let encodingVersion = 1

    private let store: LockScreenAerialStore
    private let stateURL: URL

    init(
        store: LockScreenAerialStore = LockScreenAerialStore(),
        stateURL: URL = LockScreenVideoService.defaultStateURL
    ) {
        self.store = store
        self.stateURL = stateURL
    }

    static var defaultStateURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stillwater/LockScreen/state.json")
    }

    /// Makes `source` the lock screen video. Skips the encode when the same file is already installed.
    /// `progress` receives the encoding progress from 0 to 1.
    @discardableResult
    func sync(_ source: Source, progress: @escaping LockScreenProgress = { _ in }) async throws -> LockScreenVideoInfo {
        let id = source.id.uuidString
        let fingerprint: String = switch source.content {
        case let .video(url): Self.fingerprint(of: url)
        case let .spine(job): "\(Self.encodingVersion)|spine|\(job.fingerprint)"
        }
        let installed = store.installedIDs() == [id]
            && FileManager.default.fileExists(atPath: store.paths.video(id: id).path)
        if installed, let state = loadState(), state.id == id, state.fingerprint == fingerprint {
            return info(id: id, width: state.width, height: state.height)
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("Stillwater-LockScreen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let video = staging.appendingPathComponent("video.mov")
        let thumbnail = staging.appendingPathComponent("thumbnail.png")
        let size: CGSize = switch source.content {
        case let .video(url):
            try await LockScreenTranscoder.transcode(
                source: url, to: video, thumbnail: thumbnail, progress: progress
            )
        case let .spine(job):
            try await LockScreenSpineRenderer.render(job, to: video, thumbnail: thumbnail, progress: progress)
        }
        try Task.checkCancellation()
        try store.install(entry: LockScreenEntry(id: id, name: source.title), video: video, thumbnail: thumbnail)
        let (width, height) = (Int(size.width), Int(size.height))
        saveState(State(id: id, fingerprint: fingerprint, width: width, height: height))
        return info(id: id, width: width, height: height)
    }

    private func info(id: String, width: Int, height: Int) -> LockScreenVideoInfo {
        let attributes = try? FileManager.default.attributesOfItem(atPath: store.paths.video(id: id).path)
        let bytes = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        return LockScreenVideoInfo(fileSize: bytes, width: width, height: height)
    }

    /// Removes Stillwater's video from the aerial library, if there is one.
    func removeAll() {
        guard !store.installedIDs().isEmpty else { return }
        store.removeAll()
        try? FileManager.default.removeItem(at: stateURL)
    }

    private func loadState() -> State? {
        (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
    }

    private func saveState(_ state: State) {
        try? FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }

    private static func fingerprint(of url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        let modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return "\(encodingVersion)|\(url.path)|\(size)|\(modified)"
    }
}
