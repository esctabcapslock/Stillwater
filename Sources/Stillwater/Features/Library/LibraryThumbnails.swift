import AVFoundation
import SwiftUI

struct VideoThumbnail: View {
    let url: URL?
    let kind: WallpaperKind
    let spinePreview: () async -> NSView?
    let spineThumbnail: () async -> NSImage?
    let thumbnailGeneration: Int
    let releaseSpinePreview: () -> Void
    let spinePlacement: SpinePlacement
    let spineAnimation: String
    let desktopTime: () -> Double?
    let syncSpinePreview: (NSView) -> Void
    @State private var spineView: NSView?
    @State private var thumbnailView: NSView?
    @State private var image: NSImage?
    @State private var hoverImage: NSImage?
    @State private var isOnScreen = false
    @State private var hoverTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { _ in
            Group {
                if kind.isSpine, let displayedView = spineView ?? thumbnailView {
                    SpinePreviewHost(
                        view: displayedView,
                        placement: spinePlacement,
                        referenceSize: NSScreen.main?.frame.size ?? CGSize(width: 1280, height: 720)
                    )
                } else if let shown = hoverImage ?? image {
                    Image(nsImage: shown)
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
                hoverTask?.cancel()
                // Decoded thumbnails are large; a tile that scrolled away keeps none of them. They are loaded
                // again by `task` when the tile reappears.
                thumbnailView = nil
                image = nil
                hoverImage = nil
                guard kind.isSpine else { return }
                spineView = nil
                releaseSpinePreview()
            }
            .onHover { hovering in
                if kind.isSpine {
                    setHovering(hovering)
                } else {
                    showDesktopFrame(hovering)
                }
            }
            .task(id: taskID) {
                // A tile that scrolled away meanwhile must not store what it finished loading.
                if kind.isSpine {
                    let stored = await spineThumbnail()
                    if let stored, !Task.isCancelled { thumbnailView = StaticSpineImageView(image: stored) }
                } else if let url {
                    let frame = await VideoFrameSelector.representativeFrame(for: url)
                    if let frame, !Task.isCancelled { image = NSImage(cgImage: frame, size: .zero) }
                }
            }
        }
    }

    private var taskID: String {
        "\(url?.absoluteString ?? (kind.isSpine ? "spine" : "none")):\(spineAnimation):\(thumbnailGeneration)"
    }

    /// While hovering the on-desktop video, show the frame it is playing right now.
    private func showDesktopFrame(_ hovering: Bool) {
        hoverTask?.cancel()
        guard hovering, let url, let time = desktopTime() else {
            hoverImage = nil
            return
        }
        hoverTask = Task {
            guard let frame = await VideoFrameSelector.frame(for: url, at: time), !Task.isCancelled else { return }
            hoverImage = NSImage(cgImage: frame, size: .zero)
        }
    }

    /// Starts the live Spine view shortly after the pointer enters the tile and releases it on exit.
    private func setHovering(_ hovering: Bool) {
        hoverTask?.cancel()
        guard hovering else {
            spineView = nil
            releaseSpinePreview()
            return
        }
        hoverTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, isOnScreen else { return }
            let preview = await spinePreview()
            guard !Task.isCancelled, isOnScreen else {
                releaseSpinePreview()
                return
            }
            spineView = preview
            if let preview { syncSpinePreview(preview) }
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
