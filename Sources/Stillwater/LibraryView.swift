import AVFoundation
import SwiftUI

struct LibraryView: View {
    @ObservedObject var library: WallpaperLibrary
    @State private var filter = LibraryFilter.all
    @State private var searchText = ""

    private let columns = [GridItem(.adaptive(minimum: 240), spacing: 20)]

    private var visibleWallpapers: [Wallpaper] {
        library.wallpapers.filter { wallpaper in
            filter.includes(wallpaper, activeID: library.activeWallpaperID)
                && (searchText.isEmpty || wallpaper.title.localizedCaseInsensitiveContains(searchText))
        }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            detail
                .navigationTitle(filter.title)
                .navigationSubtitle("\(visibleWallpapers.count) items")
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search")
        .toolbar { toolbarContent }
        .modifier(LibraryDropModifier { library.importDropped($0) })
        .alert("Something went wrong", isPresented: Binding(
            get: { library.errorMessage != nil },
            set: { if !$0 { library.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: $filter) {
            Section("Library") {
                ForEach([LibraryFilter.all, .onDesktop, .spine, .video], id: \.self) { item in
                    Label(item.title, systemImage: item.symbol)
                        .badge(library.wallpapers.filter {
                            item.includes($0, activeID: library.activeWallpaperID)
                        }.count)
                }
            }
            Section("Desktop") {
                Toggle(isOn: Binding(
                    get: { library.spineInteractionEnabled },
                    set: { library.setSpineInteractionEnabled($0) }
                )) {
                    Label("Interaction", systemImage: "hand.draw")
                }
                .help("Click and hold on the desktop, then drag to move the Spine target.")
                Toggle(isOn: Binding(
                    get: { library.spineDebugMode },
                    set: { library.setSpineDebugMode($0) }
                )) {
                    Label("Debug Overlay", systemImage: "viewfinder.circle")
                }
                .help("Show Spine collider outlines and tracking targets.")
                Button {
                    library.exportDebugCapture()
                } label: {
                    Label("Export Capture…", systemImage: "camera")
                }
                .buttonStyle(.plain)
                .disabled(library.activeWallpaperID == nil)
                .help("Save a full-size PNG of the active Spine wallpaper, including debug overlays.")
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                // macOS 14 renamed the selector from showPreferencesWindow:.
                if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                }
            } label: {
                Label("Settings", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .help("Open settings (\u{2318},)")
        }
    }

    private var detail: some View {
        Group {
            if library.wallpapers.isEmpty {
                emptyState
            } else if visibleWallpapers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(searchText.isEmpty ? "Nothing Here Yet" : "No Results")
                        .font(.title3.weight(.semibold))
                    Text(searchText.isEmpty ? "Apply a wallpaper to see it here." : "Try a different search.")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(visibleWallpapers) { wallpaper in
                            tile(for: wallpaper)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Import Spine…", systemImage: "figure.arms.open") { library.importSpine() }
                Button("Import Video…", systemImage: "film") { library.importWallpaper() }
            } label: {
                Label("Import", systemImage: "plus")
            }
            .help("Add a wallpaper to the library.")
        }
    }

    /// A slim status strip that only appears while there is something to report.
    @ViewBuilder
    private var statusBar: some View {
        let showsUpscale = library.spineUpscaleStatus != .off
        if showsUpscale || library.spineInteractionEnabled {
            HStack(spacing: 16) {
                SpineUpscaleStatusLabel(status: library.spineUpscaleStatus)
                Spacer()
                if library.spineInteractionEnabled {
                    Label(
                        library.isSpineDragging ? "Dragging" : "Hold and drag on the desktop",
                        systemImage: library.isSpineDragging ? "hand.draw.fill" : "hand.draw"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func tile(for wallpaper: Wallpaper) -> WallpaperTile {
        let preview: () async -> NSView? = { await library.spinePreviewView(for: wallpaper) }
        let thumbnail: () async -> NSImage? = { await library.spineThumbnail(for: wallpaper) }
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
            spineThumbnail: thumbnail,
            thumbnailGeneration: library.thumbnailGeneration,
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
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)
            Text("No Wallpapers")
                .font(.title2.weight(.semibold))
            Text("Import a Spine character or a video to animate your desktop.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Import Spine…") { library.importSpine() }
                    .buttonStyle(.borderedProminent)
                Button("Import Video…") { library.importWallpaper() }
            }
            .controlSize(.large)
            .padding(.top, 10)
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
    let spineThumbnail: () async -> NSImage?
    let thumbnailGeneration: Int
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

    @State private var showAdjustments = false
    @State private var isHovering = false
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            thumbnail
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(wallpaper.title)
                        .font(.headline)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if kind.isSpine || kind == .video {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showAdjustments.toggle() }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(showAdjustments ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(kind == .video ? "Sound and subtitles" : "Animation, scale, and position")
                }
                Button(isActive ? "Applied" : "Apply", action: apply)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isActive)
            }
            .padding(.horizontal, 2)
            if showAdjustments {
                adjustments
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .contextMenu {
            Button("Apply", action: apply).disabled(isActive)
            if kind.isSpine || kind == .video {
                Button(showAdjustments ? "Hide Adjustments" : "Adjust…") {
                    withAnimation(.easeInOut(duration: 0.2)) { showAdjustments.toggle() }
                }
            }
            Divider()
            Button("Remove from Library", role: .destructive) { confirmsRemoval = true }
        }
        .confirmationDialog(
            "Remove \u{201C}\(wallpaper.title)\u{201D} from the library?",
            isPresented: $confirmsRemoval,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text("The original files are not deleted.")
        }
        .onHover { isHovering = $0 }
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
        .sheet(isPresented: $showInteractionDetails) {
            InteractionProfileDetailsSheet(details: currentInteractionDetails, error: interactionDetailsError)
                .frame(minWidth: 380, minHeight: 320)
        }
    }

    private var subtitle: String {
        if isActive { return "On Desktop · \(kind.displayName)" }
        return kind.displayName
    }

    private var thumbnail: some View {
        VideoThumbnail(
            url: url,
            kind: kind,
            spinePreview: spinePreview,
            spineThumbnail: spineThumbnail,
            thumbnailGeneration: thumbnailGeneration,
            releaseSpinePreview: releaseSpinePreview,
            spinePlacement: {
                let placement = placementsByAnimation[selectedAnimation] ?? SpineAnimationPlacement()
                return SpinePlacement(scale: placement.scale, offsetX: placement.offsetX, offsetY: placement.offsetY)
            }(),
            spineAnimation: selectedAnimation
        )
        .aspectRatio(16 / 10, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isActive ? Color.accentColor : Color.primary.opacity(0.1),
                    lineWidth: isActive ? 2.5 : 1
                )
        }
        .overlay(alignment: .topLeading) {
            if isActive {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .font(.system(size: 18))
                    .padding(8)
                    .help("Currently on your desktop")
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovering {
                TileMoreMenu(isActive: isActive, apply: apply) { confirmsRemoval = true }
                    .transition(.opacity)
            }
        }
        .shadow(color: .black.opacity(isHovering ? 0.22 : 0.1), radius: isHovering ? 10 : 4, y: 2)
        .animation(.easeOut(duration: 0.15), value: isHovering)
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 12) {
            if kind == .video {
                Toggle("Play sound", isOn: Binding(
                    get: { wallpaper.audioEnabled },
                    set: { updateSettings($0, nil) }
                ))
                Toggle("Show subtitles", isOn: Binding(
                    get: { wallpaper.subtitlesEnabled },
                    set: { updateSettings(nil, $0) }
                ))
            } else {
                spineAdjustments
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    @ViewBuilder
    private var spineAdjustments: some View {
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
                    Text(String(format: "%@ · %.1f s", animation.name, animation.duration)).tag(animation.name)
                }
            }
        }
        slider("Scale", value: $scale, range: 0.25 ... 2.5, format: "%.2f×")
        slider("Horizontal", value: $offsetX, range: -1000 ... 1000, format: "%.0f pt")
        slider("Vertical", value: $offsetY, range: -1000 ... 1000, format: "%.0f pt")
        HStack {
            Button("Reset Position") {
                offsetX = 0
                offsetY = 0
                persistPlacement()
            }
            Button("Reset All") {
                scale = 1
                offsetX = 0
                offsetY = 0
                persistPlacement()
            }
            Spacer()
        }
        .controlSize(.small)
        Divider()
        Label(
            interactionTargetBone.map { "Mouse drag moves \($0)" } ?? "No drag target in this skeleton",
            systemImage: interactionTargetBone == nil ? "cursorarrow" : "hand.draw"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        if kind == .interactionSpine {
            Button {
                let result = interactionProfileDetails()
                currentInteractionDetails = result.details
                interactionDetailsError = result.error
                showAdjustments = false
                showInteractionDetails = true
            } label: {
                let detected = wallpaper.lobbyProfileBookmark != nil
                Label(
                    detected ? "Interaction data detected" : "Interaction data not confirmed",
                    systemImage: detected ? "checkmark.circle" : "exclamationmark.triangle"
                )
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private func slider(
        _ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value.wrappedValue)).font(.caption.monospacedDigit())
            }
            Slider(value: value, in: range)
                .onChange(of: value.wrappedValue) { _ in persistPlacement() }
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
