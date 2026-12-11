import Foundation
import Metal
import SpineC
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
        guard let result = spine_atlas_load(text) else {
            throw SpineLoadError.atlasInvalid(url.lastPathComponent)
        }
        // Disposing the result frees only the result and its message, never the atlas.
        defer { spine_atlas_result_dispose(result) }
        if let error = spine_atlas_result_get_error(result) {
            if let atlas = spine_atlas_result_get_atlas(result) { spine_atlas_dispose(atlas) }
            throw SpineLoadError.atlasInvalid(String(cString: error))
        }
        guard let atlas = spine_atlas_result_get_atlas(result) else {
            throw SpineLoadError.atlasInvalid(url.lastPathComponent)
        }
        guard let pages = spine_atlas_get_pages(atlas), spine_array_atlas_page_size(pages) > 0 else {
            spine_atlas_dispose(atlas)
            throw SpineLoadError.atlasInvalid("no pages in \(url.lastPathComponent)")
        }
        return atlas
    }

    /// Page paths are stored as written in the atlas file, relative to the folder that holds it.
    /// Each page carries its own premultiplied-alpha flag.
    private static func loadPages(
        atlas: spine_atlas,
        atlasURL: URL,
        blendSpace: SpineBlendSpace,
        device: MTLDevice
    ) throws -> [MTLTexture] {
        let folder = atlasURL.deletingLastPathComponent()
        guard let pages = spine_atlas_get_pages(atlas), let buffer = spine_array_atlas_page_buffer(pages) else {
            return []
        }
        let count = Int(spine_array_atlas_page_size(pages))
        var textures: [(index: Int, texture: MTLTexture)] = []
        for position in 0 ..< count {
            guard let page = buffer[position], let path = spine_atlas_page_get_texture_path(page) else {
                throw SpineLoadError.atlasInvalid("missing path for page \(position)")
            }
            let url = folder.appendingPathComponent(String(cString: path))
            let texture = try SpinePageTexture.load(
                url: url,
                storedPremultiplied: spine_atlas_page_get_pma(page),
                blendSpace: blendSpace,
                device: device
            )
            textures.append((Int(spine_atlas_page_get_index(page)), texture))
        }
        // Draw batches name pages by their index, which is their position in the atlas file.
        return textures.sorted { $0.index < $1.index }.map(\.texture)
    }

    // MARK: - Skeleton data

    private static func loadSkeletonData(url: URL, atlas: spine_atlas) throws -> spine_skeleton_data {
        guard let bytes = try? Data(contentsOf: url) else {
            throw SpineLoadError.fileUnreadable(url)
        }
        // The path only names the skeleton data after the file.
        guard let result = isJSON(bytes, url: url)
            ? String(data: bytes, encoding: .utf8).flatMap({ spine_skeleton_data_load_json(atlas, $0, url.path) })
            : bytes.withUnsafeBytes({ buffer in
                spine_skeleton_data_load_binary(
                    atlas,
                    buffer.bindMemory(to: UInt8.self).baseAddress,
                    Int32(clamping: buffer.count),
                    url.path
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
        guard let list = spine_skeleton_data_get_animations(data),
              let buffer = spine_array_animation_buffer(list)
        else { return [] }
        return (0 ..< Int(spine_array_animation_size(list))).compactMap { index in
            guard let handle = buffer[index], let name = spine_animation_get_name(handle) else { return nil }
            return SpineAnimation(
                name: String(cString: name),
                duration: spine_animation_get_duration(handle),
                handle: handle
            )
        }
    }
}
