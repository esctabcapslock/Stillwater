import CoreML
import CryptoKit
import Foundation

/// A downloadable Core ML upscaling model (native 4x).
struct UpscaleModel: Identifiable {
    struct RemoteFile {
        let url: URL
        let sha256: String
        /// Path inside the model folder, or the archive name when `isArchive` is true.
        let relativePath: String
    }

    let id: String
    let name: String
    let license: String
    let approximateSize: String
    /// Square input size in pixels the model was exported with.
    let inputSize: Int
    let files: [RemoteFile]
    /// When true, the single file is a zip that contains a `.mlpackage`.
    let isArchive: Bool
}

enum UpscaleModelCatalog {
    private static let archwiz = "https://huggingface.co/ddutchie/archwiz-upscalers/resolve/main/"
    private static let compactRoot = "https://huggingface.co/languel/genereticore-upscalers-coreml/resolve/main/"
    private static let compact = compactRoot + "upscalers/animevideo/256.mlpackage/"

    static let models: [UpscaleModel] = [
        UpscaleModel(
            id: "realesrgan-anime-6b",
            name: "Real-ESRGAN Anime 6B",
            license: "BSD-3-Clause",
            approximateSize: "8 MB",
            inputSize: 512,
            files: [.init(
                url: URL(string: archwiz + "RealESRGAN_x4plus_anime_6B.mlpackage.zip")!,
                sha256: "a1ae41e2217c5a7db5605266b399bb1e0c36b21d4166793cf25968f48e113674",
                relativePath: "model.zip"
            )],
            isArchive: true
        ),
        UpscaleModel(
            id: "realesrgan-animevideo-v3",
            name: "Real-ESRGAN AnimeVideo v3 (compact)",
            license: "BSD-3-Clause",
            approximateSize: "1.3 MB",
            inputSize: 266,
            files: [
                .init(
                    url: URL(string: compact + "Manifest.json")!,
                    sha256: "1531b0e1e8214b10c4622388356d6ae9e03de62ae10e5ae64600c6645fcae52a",
                    relativePath: "model.mlpackage/Manifest.json"
                ),
                .init(
                    url: URL(string: compact + "Data/com.apple.CoreML/model.mlmodel")!,
                    sha256: "03579416ddd23ba040a6d9bf4a519ff651ba77cff3885a424f45dbff4e33f284",
                    relativePath: "model.mlpackage/Data/com.apple.CoreML/model.mlmodel"
                ),
                .init(
                    url: URL(string: compact + "Data/com.apple.CoreML/weights/weight.bin")!,
                    sha256: "4ac91a1ca2f47c8022ea2063b93f72fcf51dab04f954f1c31f6585086699f1bf",
                    relativePath: "model.mlpackage/Data/com.apple.CoreML/weights/weight.bin"
                ),
                .init(
                    url: URL(string: compactRoot + "LICENSE")!,
                    sha256: "4a699ec4863d96a91fc265948a0c90033f7e8735d515524dcf3444736406e0c2",
                    relativePath: "LICENSE.txt"
                )
            ],
            isArchive: false
        )
    ]

    static func model(id: String) -> UpscaleModel? {
        models.first { $0.id == id }
    }
}

/// Downloads, compiles, and removes upscaling models under Application Support.
@MainActor
final class UpscaleModelStore: ObservableObject {
    enum State: Equatable {
        case idle
        case working
        case failed(String)
    }

    static let shared = UpscaleModelStore()

    @Published private(set) var states: [String: State] = [:]
    /// Called after a model is removed so callers can drop a selection that points at it.
    var onRemove: ((String) -> Void)?

    nonisolated static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stillwater/Models", isDirectory: true)
    }

    nonisolated static func compiledModelURL(for id: String) -> URL? {
        let url = root.appendingPathComponent(id).appendingPathComponent("compiled.mlmodelc")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isInstalled(_ model: UpscaleModel) -> Bool {
        Self.compiledModelURL(for: model.id) != nil
    }

    func state(for model: UpscaleModel) -> State {
        states[model.id] ?? .idle
    }

    func install(_ model: UpscaleModel) {
        guard state(for: model) != .working else { return }
        states[model.id] = .working
        Task {
            do {
                try await Self.download(model)
                states[model.id] = .idle
            } catch {
                try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(model.id))
                states[model.id] = .failed(error.localizedDescription)
            }
        }
    }

    func remove(_ model: UpscaleModel) {
        try? FileManager.default.removeItem(at: Self.root.appendingPathComponent(model.id))
        states[model.id] = .idle
        onRemove?(model.id)
    }

    func totalSizeDescription() -> String {
        var total = 0
        let files = FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: [.fileSizeKey])
        for case let url as URL in files ?? NSEnumerator() {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }

    private nonisolated static func download(_ model: UpscaleModel) async throws {
        let directory = root.appendingPathComponent(model.id, isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in model.files {
            let (temporary, response) = try await URLSession.shared.download(from: file.url)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            let digest = try SHA256.hash(data: Data(contentsOf: temporary))
                .map { String(format: "%02x", $0) }.joined()
            guard digest == file.sha256 else { throw CocoaError(.fileReadCorruptFile) }
            let destination = directory.appendingPathComponent(file.relativePath)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        var package = directory.appendingPathComponent("model.mlpackage")
        if model.isArchive {
            let extracted = directory.appendingPathComponent("extracted", isDirectory: true)
            try run("/usr/bin/ditto", ["-x", "-k", directory.appendingPathComponent("model.zip").path, extracted.path])
            let found = try FileManager.default.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "mlpackage" }
            guard let found else { throw CocoaError(.fileReadCorruptFile) }
            try FileManager.default.moveItem(at: found, to: package)
            // Keep the license and attribution files that ship with the model.
            for notice in ["LICENSE.txt", "ATTRIBUTION.txt"] {
                let source = extracted.appendingPathComponent(notice)
                if FileManager.default.fileExists(atPath: source.path) {
                    try FileManager.default.moveItem(at: source, to: directory.appendingPathComponent(notice))
                }
            }
            try? FileManager.default.removeItem(at: extracted)
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("model.zip"))
        }
        package = directory.appendingPathComponent("model.mlpackage")
        let compiled = try await MLModel.compileModel(at: package)
        try FileManager.default.moveItem(at: compiled, to: directory.appendingPathComponent("compiled.mlmodelc"))
        try? FileManager.default.removeItem(at: package)
    }

    private nonisolated static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
