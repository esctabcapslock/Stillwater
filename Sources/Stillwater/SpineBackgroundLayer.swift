import AppKit
import MetalKit
import Spine
import SpineiOS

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
        let drawable = try await Spine.SkeletonDrawableWrapper.fromFile(
            atlasFile: files.atlas,
            skeletonFile: files.skeleton
        )
        let controller = Spine.SpineController(onInitialized: { controller in
            let animations = controller.skeletonData.animations
            guard let animation = animations.first(where: { $0.name == animationName }) ?? animations.first else {
                return
            }
            _ = controller.animationState.setAnimation(trackIndex: 0, animation: animation, loop: true)
        })
        let view = Spine.SpineUIView(
            drawable: drawable,
            controller: controller,
            mode: .fit,
            boundsProvider: Spine.RawBounds(
                x: Double(camera.minX),
                y: Double(camera.minY),
                width: Double(camera.width),
                height: Double(camera.height)
            )
        )
        configure(view)
        return view
    }

    static func make43(files: (skeleton: URL, atlas: URL), camera: CGRect) async throws -> NSView {
        let drawable = try await SpineiOS.SkeletonDrawableWrapper.fromFile(
            atlasFile: files.atlas,
            skeletonFile: files.skeleton
        )
        let controller = SpineiOS.SpineController(onInitialized: { controller in
            let names = (0 ..< controller.skeletonData.animations.count)
                .compactMap { controller.skeletonData.animations[$0]?.name }
            guard let name = names.contains(animationName) ? animationName : names.first else { return }
            _ = controller.animationState.setAnimation(0, name, true)
        })
        let view = SpineiOS.SpineUIView(
            drawable: drawable,
            controller: controller,
            mode: .fit,
            boundsProvider: SpineiOS.RawBounds(
                x: Double(camera.minX),
                y: Double(camera.minY),
                width: Double(camera.width),
                height: Double(camera.height)
            )
        )
        configure(view)
        return view
    }

    private static func configure(_ view: MTKView) {
        view.framebufferOnly = false
        view.sampleCount = SpineRenderingSettings.sampleCount()
        view.preferredFramesPerSecond = SpineRenderingSettings.frameRate
    }
}
