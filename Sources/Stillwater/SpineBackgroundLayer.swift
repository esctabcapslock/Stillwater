import AppKit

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

    static func make(asset: any SpineRigAsset, camera: CGRect) throws -> NSView {
        let scene = asset.makeScene()
        scene.visibleRegion = camera
        scene.on(.prepare) { scene in
            guard let name = scene.animation(named: animationName)?.name ?? scene.animations.first?.name else { return }
            scene.play(name, track: 0, loop: true)
        }
        return try SpineRenderingSettings.makeView(controller: scene)
    }
}
