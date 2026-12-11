import AppKit
import StillwaterSpine42
import StillwaterSpine43

extension LobbyInteractionProfile {
    /// A background exported as its own skeleton beside the character (a second `.skel`), named by the
    /// scene record. Returns nil when the scene root is the character itself or the files are missing.
    func backgroundFiles(besides skeletonURL: URL) -> (skeleton: URL, atlas: URL)? {
        guard let name = sceneLayout?.skeletonRootName.lowercased(), !name.isEmpty,
              name != skeletonURL.deletingPathExtension().lastPathComponent.lowercased() else { return nil }
        let folder = skeletonURL.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        func file(_ ext: String) -> URL? {
            files.first { candidate in
                candidate.pathExtension.lowercased() == ext
                    && candidate.deletingPathExtension().lastPathComponent.lowercased() == name
            }
        }
        guard let skeleton = file("skel"), let atlas = file("atlas") else { return nil }
        return (skeleton, atlas)
    }
}

/// Builds the background layer drawn behind the character. It shares the character's camera so both stay aligned.
@MainActor
enum SpineBackgroundLayer {
    private static let animationName = "Idle_01"

    static func make42(files: (skeleton: URL, atlas: URL), camera: CGRect) async throws -> NSView {
        let asset = try await StillwaterSpine42.SpineAsset.load(
            atlasURL: files.atlas,
            skeletonURL: files.skeleton,
            blendSpace: .linear
        )
        let controller = StillwaterSpine42.SpineSceneController(
            instance: StillwaterSpine42.SpineInstance(asset: asset),
            visibleRegion: camera
        )
        controller.on(.prepare) { controller in
            guard let animation = controller.animation(named: animationName) ?? controller.animations.first else {
                return
            }
            controller.playback.play(animation, track: 0, loop: true)
        }
        return try SpineRenderingSettings.makeView(controller: controller)
    }

    static func make43(files: (skeleton: URL, atlas: URL), camera: CGRect) async throws -> NSView {
        let asset = try await StillwaterSpine43.SpineAsset.load(
            atlasURL: files.atlas,
            skeletonURL: files.skeleton,
            blendSpace: .linear
        )
        let controller = StillwaterSpine43.SpineSceneController(
            instance: StillwaterSpine43.SpineInstance(asset: asset),
            visibleRegion: camera
        )
        controller.on(.prepare) { controller in
            guard let animation = controller.animation(named: animationName) ?? controller.animations.first else {
                return
            }
            controller.playback.play(animation, track: 0, loop: true)
        }
        return try SpineRenderingSettings.makeView(controller: controller)
    }
}
