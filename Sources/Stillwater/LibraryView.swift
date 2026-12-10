import AVFoundation
import SwiftUI

struct LibraryView: View {
    @ObservedObject var library: WallpaperLibrary
    @Environment(\.colorScheme) private var colorScheme

    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            header
            if library.wallpapers.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(library.wallpapers) { wallpaper in
                            tile(for: wallpaper)
                        }
                    }
                    .padding(22)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(colorScheme)
        .alert("Something went wrong", isPresented: Binding(
            get: { library.errorMessage != nil },
            set: { if !$0 { library.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Stillwater")
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Text("Your desktop, in motion")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    library.setSpineInteractionEnabled(!library.spineInteractionEnabled)
                } label: {
                    Label(
                        "Interact: \(library.spineInteractionEnabled ? "On" : "Off")",
                        systemImage: library.spineInteractionEnabled ? "hand.draw.fill" : "hand.draw"
                    )
                }
                .buttonStyle(.bordered)
                .tint(library.spineInteractionEnabled ? .green : .secondary)
                .help("Click and hold on the Finder desktop, then drag to move the Spine IK target.")
                Button {
                    library.setSpineDebugMode(!library.spineDebugMode)
                } label: {
                    Label(
                        "Debug: \(library.spineDebugMode ? "On" : "Off")",
                        systemImage: library.spineDebugMode ? "viewfinder" : "viewfinder.circle"
                    )
                }
                .id(library.spineDebugMode)
                .buttonStyle(.bordered)
                .tint(library.spineDebugMode ? .orange : .secondary)
                .help("Show Spine collider outlines and tracking targets.")
                Button {
                    // macOS 14 renamed the selector from showPreferencesWindow:.
                    if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
                        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                    }
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)
                .help("Open Spine rendering settings.")
                Button {
                    library.exportDebugCapture()
                } label: {
                    Label("Export Capture", systemImage: "camera")
                }
                .buttonStyle(.bordered)
                .disabled(library.activeWallpaperID == nil)
                .help("Save a full-size PNG of the active Spine preview, including debug overlays.")
                if library.spineInteractionEnabled {
                    Label(
                        library.isSpineDragging ? "Drag detected" : "Enabled · hold and drag on desktop",
                        systemImage: library.isSpineDragging ? "hand.draw.fill" : "hand.draw"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                }

                Button {
                    library.importSpine()
                } label: {
                    Label("Import Spine", systemImage: "figure.arms.open")
                }
                .buttonStyle(.bordered)

                Button {
                    library.importWallpaper()
                } label: {
                    Label("Import Video", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .background(.bar)
    }

    private func tile(for wallpaper: Wallpaper) -> WallpaperTile {
        let preview: () async -> NSView? = { await library.spinePreviewView(for: wallpaper) }
        let releasePreview: () -> Void = { library.releaseSpinePreview(for: wallpaper) }
        let updateAnimation: (String) -> Void = { animation in
            library.updateSpineAnimation(for: wallpaper, animation: animation)
        }
        let updatePlacement: (String, Double, Double, Double) -> Void = { animation, scale, offsetX, offsetY in
            library.updateSpinePlacement(
                for: wallpaper,
                animation: animation,
                scale: scale,
                offsetX: offsetX,
                offsetY: offsetY
            )
        }
        let updateSettings: (Bool?, Bool?) -> Void = { audio, subtitles in
            library.updateSettings(for: wallpaper, audioEnabled: audio, subtitlesEnabled: subtitles)
        }
        return WallpaperTile(
            wallpaper: wallpaper,
            isActive: library.activeWallpaperID == wallpaper.id,
            url: wallpaper.kind == .video ? library.resolvedURL(for: wallpaper) : nil,
            kind: wallpaper.kind,
            interactionProfileDetails: { library.interactionProfileDetails(for: wallpaper) },
            spinePreview: preview,
            releaseSpinePreview: releasePreview,
            spineAnimations: wallpaper.spineAnimations,
            interactionTargetBone: wallpaper.spineInteractionTargetBone,
            updateAnimation: updateAnimation,
            apply: { library.apply(wallpaper) },
            updateSettings: updateSettings,
            updatePlacement: updatePlacement,
            remove: { library.remove(wallpaper) }
        )
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "play.rectangle")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.secondary)
            Text("No wallpapers yet")
                .font(.title3.weight(.medium))
            Text("Import a video to set it as your animated desktop background.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Choose a Video…") { library.importWallpaper() }
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

private struct WallpaperTile: View {
    let wallpaper: Wallpaper
    let isActive: Bool
    let url: URL?
    let kind: WallpaperKind
    let interactionProfileDetails: () -> (details: InteractionProfileDetails?, error: String?)
    let spinePreview: () async -> NSView?
    let releaseSpinePreview: () -> Void
    let spineAnimations: [SpineAnimationInfo]
    let interactionTargetBone: String?
    let updateAnimation: (String) -> Void
    let apply: () -> Void
    let updateSettings: (Bool?, Bool?) -> Void
    let updatePlacement: (String, Double, Double, Double) -> Void
    let remove: () -> Void
    @State private var scale = 1.0
    @State private var offsetX = 0.0
    @State private var offsetY = 0.0
    @State private var selectedAnimation = ""
    @State private var placementsByAnimation: [String: SpineAnimationPlacement] = [:]
    @State private var showInteractionDetails = false
    @State private var currentInteractionDetails: InteractionProfileDetails?
    @State private var interactionDetailsError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                VideoThumbnail(
                    url: url,
                    kind: kind,
                    spinePreview: spinePreview,
                    releaseSpinePreview: releaseSpinePreview,
                    spinePlacement: {
                        let placement = placementsByAnimation[selectedAnimation] ?? SpineAnimationPlacement()
                        return SpinePlacement(
                            scale: placement.scale,
                            offsetX: placement.offsetX,
                            offsetY: placement.offsetY
                        )
                    }(),
                    spineAnimation: selectedAnimation
                )
                .frame(height: 118)
                .clipped()
                Menu {
                    Button("Remove from Library", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 28)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 5))
                }
                .menuStyle(.borderlessButton)
                .padding(8)
            }
            if kind == .video {
                HStack(spacing: 12) {
                    Toggle("Sound", isOn: Binding(
                        get: { wallpaper.audioEnabled },
                        set: { updateSettings($0, nil) }
                    ))
                    Toggle("Subtitles", isOn: Binding(
                        get: { wallpaper.subtitlesEnabled },
                        set: { updateSettings(nil, $0) }
                    ))
                }
                .toggleStyle(.checkbox)
                .font(.caption)
                .padding(.horizontal, 11)
                .padding(.bottom, 9)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    if !spineAnimations.isEmpty {
                        Picker("Animation", selection: Binding(
                            get: { selectedAnimation },
                            set: { animation in
                                selectedAnimation = animation
                                loadPlacement(for: animation)
                                updateAnimation(animation)
                            }
                        )) {
                            ForEach(spineAnimations) { animation in
                                Text(String(
                                    format: "%@ · %.2f s · %@",
                                    animation.name,
                                    animation.duration,
                                    interactionTargetBone.map { "Drag IK: \($0)" } ?? "No IK drag target"
                                ))
                                .tag(animation.name)
                            }
                        }
                        .labelsHidden()
                    }
                    HStack {
                        Text("Scale")
                        Slider(value: $scale, in: 0.25 ... 2.5)
                            .onChange(of: scale) { _ in persistPlacement() }
                        Text("\(scale, specifier: "%.2f")×")
                            .monospacedDigit()
                            .frame(width: 38, alignment: .trailing)
                    }
                    HStack {
                        Text("X offset")
                        Slider(value: $offsetX, in: -1000 ... 1000)
                            .onChange(of: offsetX) { _ in persistPlacement() }
                        Text("\(offsetX, specifier: "%.0f") pt")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                    HStack {
                        Text("Y offset")
                        Slider(value: $offsetY, in: -1000 ... 1000)
                            .onChange(of: offsetY) { _ in persistPlacement() }
                        Text("\(offsetY, specifier: "%.0f") pt")
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                    HStack {
                        Spacer()
                        Button("Reset Position") {
                            offsetX = 0
                            offsetY = 0
                            persistPlacement()
                        }
                        .buttonStyle(.borderless)
                        Button("Reset All") {
                            scale = 1
                            offsetX = 0
                            offsetY = 0
                            persistPlacement()
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .font(.caption)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(wallpaper.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(kind.displayName)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    if kind == .interactionSpine {
                        Button {
                            let result = interactionProfileDetails()
                            currentInteractionDetails = result.details
                            interactionDetailsError = result.error
                            showInteractionDetails = true
                        } label: {
                            let status = wallpaper.lobbyProfileBookmark == nil ? "not confirmed" : "detected"
                            let symbol = wallpaper.lobbyProfileBookmark == nil
                                ? "exclamationmark.triangle"
                                : "doc.text.magnifyingglass"
                            Label(
                                "Interaction data · \(status)",
                                systemImage: symbol
                            )
                        }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .foregroundStyle(wallpaper.lobbyProfileBookmark == nil ? Color.orange : Color.accentColor)
                    }
                    if isActive {
                        Text("On Desktop")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                    }
                    if kind.isSpine {
                        Label(
                            interactionTargetBone.map { "Mouse drag: \($0)" } ?? "No IK drag target",
                            systemImage: interactionTargetBone == nil ? "cursorarrow" : "hand.draw"
                        )
                        .font(.caption2)
                        .foregroundStyle(interactionTargetBone == nil ? Color.secondary : Color.accentColor)
                        Text(
                            spineAnimations.map { String(format: "%@ · %.2f s", $0.name, $0.duration) }
                                .joined(separator: "  •  ")
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(
                            spineAnimations.map { String(format: "%@ · %.2f s", $0.name, $0.duration) }
                                .joined(separator: "  •  ")
                        )
                    }
                }
                Spacer(minLength: 0)
                Button(action: apply) {
                    Text(isActive ? "Applied" : "Apply")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isActive)
            }
            .padding(11)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .onAppear {
            placementsByAnimation = wallpaper.spinePlacementsByAnimation
            selectedAnimation = wallpaper.selectedSpineAnimation.isEmpty
                ? spineAnimations.first?.name ?? ""
                : wallpaper.selectedSpineAnimation
            loadPlacement(for: selectedAnimation)
        }
        .onChange(of: wallpaper.spineAnimation) { animation in
            guard !animation.isEmpty, animation != selectedAnimation else { return }
            placementsByAnimation = wallpaper.spinePlacementsByAnimation
            selectedAnimation = animation
            loadPlacement(for: animation)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isActive ? Color.accentColor.opacity(0.65) : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .sheet(isPresented: $showInteractionDetails) {
            InteractionProfileDetailsSheet(details: currentInteractionDetails, error: interactionDetailsError)
                .frame(minWidth: 380, minHeight: 320)
        }
    }

    private func loadPlacement(for animation: String) {
        let placement = placementsByAnimation[animation] ?? wallpaper.spinePlacementsByAnimation[animation]
            ?? SpineAnimationPlacement()
        scale = placement.scale
        offsetX = placement.offsetX
        offsetY = placement.offsetY
    }

    private func persistPlacement() {
        guard !selectedAnimation.isEmpty else { return }
        placementsByAnimation[selectedAnimation] = SpineAnimationPlacement(
            scale: scale,
            offsetX: offsetX,
            offsetY: offsetY
        )
        updatePlacement(selectedAnimation, scale, offsetX, offsetY)
    }
}

private struct VideoThumbnail: View {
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

private struct SpinePreviewHost: NSViewRepresentable {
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
