import AVFoundation
import SwiftUI

struct VideoThumbnail: View {
    let url: URL?
    let kind: WallpaperKind
    let spinePreview: () async -> NSView?
    let releaseSpinePreview: () -> Void
    let spinePlacement: SpinePlacement
    let spineAnimation: String
    @State private var spineView: NSView?
    @State private var image: NSImage?
    @State private var isOnScreen = false

    var body: some View {
        GeometryReader { _ in
            Group {
                if kind.isSpine, let spineView {
                    SpinePreviewHost(
                        view: spineView,
                        placement: spinePlacement,
                        referenceSize: NSScreen.main?.frame.size ?? CGSize(width: 1280, height: 720)
                    )
                } else if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle()
                        .fill(LinearGradient(
                            colors: [Color.accentColor.opacity(0.35), Color.indigo.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                }
            }
            .onAppear { isOnScreen = true }
            .onDisappear {
                isOnScreen = false
                guard kind.isSpine else { return }
                spineView = nil
                releaseSpinePreview()
            }
            .task(id: "\(url?.absoluteString ?? (kind.isSpine ? "spine" : "none")):\(spineAnimation)") {
                spineView = nil
                if kind.isSpine {
                    let preview = await spinePreview()
                    // The tile may have scrolled away while the view was loading; do not keep it alive.
                    guard isOnScreen else {
                        releaseSpinePreview()
                        return
                    }
                    spineView = preview
                } else if let url {
                    let asset = AVURLAsset(url: url)
                    let generator = AVAssetImageGenerator(asset: asset)
                    generator.appliesPreferredTrackTransform = true
                    if let cgImage = try? await generator.image(at: .zero).image {
                        image = NSImage(cgImage: cgImage, size: .zero)
                    }
                }
            }
        }
    }
}

struct SpinePreviewHost: NSViewRepresentable {
    let view: NSView
    let placement: SpinePlacement
    let referenceSize: CGSize

    func makeNSView(context _: Context) -> NSView {
        let container = AspectRatioPreviewContainer(content: view, placement: placement, referenceSize: referenceSize)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        return container
    }

    func updateNSView(_ container: NSView, context _: Context) {
        guard let previewContainer = container as? AspectRatioPreviewContainer else { return }
        if previewContainer.content !== view {
            previewContainer.setContent(view)
        }
        previewContainer.placement = placement
        previewContainer.referenceSize = referenceSize
        previewContainer.needsLayout = true
    }
}
