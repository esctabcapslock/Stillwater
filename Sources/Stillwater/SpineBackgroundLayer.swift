import AppKit

/// Builds the background layer drawn behind the character. It shares the character's camera so both stay aligned.
@MainActor
enum SpineBackgroundLayer {
    static func make(asset: any SpineRigAsset, camera: CGRect) throws -> NSView {
        let scene = asset.makeScene()
        scene.visibleRegion = camera
        scene.on(.prepare) { scene in
            guard let name = scene.animations.first?.name else { return }
            scene.play(name, track: 0, loop: true)
        }
        return try SpineRenderingSettings.makeView(controller: scene)
    }
}
