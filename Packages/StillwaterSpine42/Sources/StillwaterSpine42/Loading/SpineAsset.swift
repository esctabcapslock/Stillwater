import Foundation
import Metal
import SpineCppLite
import StillwaterSpineMetal

/// One animation of a loaded skeleton.
public struct SpineAnimation: Equatable, @unchecked Sendable {
    public let name: String
    public let duration: Float
    let handle: spine_animation
}

/// An atlas, its page textures and the skeleton data parsed against it.
///
/// Instances share this read-only data. The skeleton data refers to atlas regions, so it is released before the atlas.
public final class SpineAsset: @unchecked Sendable {
    let atlasHandle: spine_atlas
    let dataHandle: spine_skeleton_data
    /// Page textures, indexed by the atlas page number of each draw batch. Every page holds premultiplied alpha.
    public let pageTextures: [MTLTexture]
    public let blendSpace: SpineBlendSpace
    public let animations: [SpineAnimation]

    /// Reads the files off the main thread.
    public static func load(
        atlasURL: URL,
        skeletonURL: URL,
        blendSpace: SpineBlendSpace = .linear,
        device: MTLDevice? = MTLCreateSystemDefaultDevice()
    ) async throws -> SpineAsset {
        guard let device else { throw SpineLoadError.noMetalDevice }
        return try await Task.detached(priority: .userInitiated) {
            try SpineAsset(atlasURL: atlasURL, skeletonURL: skeletonURL, blendSpace: blendSpace, device: device)
        }.value
    }

    public init(atlasURL: URL, skeletonURL: URL, blendSpace: SpineBlendSpace, device: MTLDevice) throws {
        let atlas = try Self.loadAtlas(url: atlasURL)
        do {
            let pages = try Self.loadPages(atlas: atlas, atlasURL: atlasURL, blendSpace: blendSpace, device: device)
            let data = try Self.loadSkeletonData(url: skeletonURL, atlas: atlas)
            atlasHandle = atlas
            dataHandle = data
            pageTextures = pages
            self.blendSpace = blendSpace
            animations = Self.readAnimations(data)
        } catch {
            spine_atlas_dispose(atlas)
            throw error
        }
    }

    deinit {
        spine_skeleton_data_dispose(dataHandle)
        spine_atlas_dispose(atlasHandle)
    }

    public func animation(named name: String) -> SpineAnimation? {
        animations.first { $0.name == name }
    }

    // MARK: - Atlas

    private static func loadAtlas(url: URL) throws -> spine_atlas {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw SpineLoadError.fileUnreadable(url)
        }
        // The core does not read the page images here; each page's texture is just its index.
        guard let atlas = spine_atlas_load(text) else {
            throw SpineLoadError.atlasInvalid(url.lastPathComponent)
        }
        if let error = spine_atlas_get_error(atlas) {
            let message = String(cString: error)
            spine_atlas_dispose(atlas)
            throw SpineLoadError.atlasInvalid(message)
        }
        guard spine_atlas_get_num_image_paths(atlas) > 0 else {
            spine_atlas_dispose(atlas)
            throw SpineLoadError.atlasInvalid("no pages in \(url.lastPathComponent)")
        }
        return atlas
    }

    /// Page paths are stored as written in the atlas file, relative to the folder that holds it.
    private static func loadPages(
        atlas: spine_atlas,
        atlasURL: URL,
        blendSpace: SpineBlendSpace,
        device: MTLDevice
    ) throws -> [MTLTexture] {
        let folder = atlasURL.deletingLastPathComponent()
        let storedPremultiplied = spine_atlas_is_pma(atlas) != 0
        return try (0 ..< spine_atlas_get_num_image_paths(atlas)).map { index in
            guard let path = spine_atlas_get_image_path(atlas, index) else {
                throw SpineLoadError.atlasInvalid("missing path for page \(index)")
            }
            let url = folder.appendingPathComponent(String(cString: path))
            return try SpinePageTexture.load(
                url: url,
                storedPremultiplied: storedPremultiplied,
                blendSpace: blendSpace,
                device: device
            )
        }
    }

    // MARK: - Skeleton data

    private static func loadSkeletonData(url: URL, atlas: spine_atlas) throws -> spine_skeleton_data {
        guard let bytes = try? Data(contentsOf: url) else {
            throw SpineLoadError.fileUnreadable(url)
        }
        guard let result = isJSON(bytes, url: url)
            ? String(data: bytes, encoding: .utf8).flatMap({ spine_skeleton_data_load_json(atlas, $0) })
            : bytes.withUnsafeBytes({ buffer in
                spine_skeleton_data_load_binary(
                    atlas,
                    buffer.bindMemory(to: UInt8.self).baseAddress,
                    Int32(clamping: buffer.count)
                )
            })
        else {
            throw SpineLoadError.skeletonInvalid(url.lastPathComponent)
        }
        // Disposing the result frees only the result and its message, never the skeleton data.
        defer { spine_skeleton_data_result_dispose(result) }
        let data = spine_skeleton_data_result_get_data(result)
        if let error = spine_skeleton_data_result_get_error(result) {
            if let data { spine_skeleton_data_dispose(data) }
            throw SpineLoadError.skeletonInvalid(String(cString: error))
        }
        guard let data else {
            throw SpineLoadError.skeletonInvalid(url.lastPathComponent)
        }
        return data
    }

    private static func isJSON(_ bytes: Data, url: URL) -> Bool {
        switch url.pathExtension.lowercased() {
        case "json": return true
        case "skel": return false
        default:
            let first = bytes.first { !($0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D || $0 == 0xEF) }
            return first == UInt8(ascii: "{")
        }
    }

    private static func readAnimations(_ data: spine_skeleton_data) -> [SpineAnimation] {
        let count = Int(spine_skeleton_data_get_num_animations(data))
        guard count > 0, let list = spine_skeleton_data_get_animations(data) else { return [] }
        return (0 ..< count).compactMap { index in
            guard let handle = list[index], let name = spine_animation_get_name(handle) else { return nil }
            return SpineAnimation(
                name: String(cString: name),
                duration: spine_animation_get_duration(handle),
                handle: handle
            )
        }
    }
}
