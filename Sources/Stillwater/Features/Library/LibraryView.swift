import AVFoundation
import SwiftUI

struct LibraryView: View {
    @ObservedObject var library: WallpaperLibrary
    @State private var filter = LibraryFilter.all
    @State private var searchText = ""
    @State private var inspectedID: UUID?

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
        .sheet(isPresented: Binding(
            get: { !library.missingWallpapers.isEmpty },
            set: { _ in }
        )) {
            MissingWallpapersSheet(library: library)
                .interactiveDismissDisabled()
        }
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
                AllSoundsSwitch()
                SidebarSwitchRow(isOn: Binding(
                    get: { library.spineInteractionEnabled },
                    set: { library.setSpineInteractionEnabled($0) }
                )) {
                    Label("Interaction", systemImage: "hand.draw")
                }
                .help("Click and hold on the desktop, then drag to move the Spine target.")
                SidebarSwitchRow(isOn: Binding(
                    get: { library.lockScreenVideoEnabled },
                    set: { library.setLockScreenVideoEnabled($0) }
                )) {
                    Label("Lock Screen", systemImage: "lock.display")
                }
                .help("Play the active wallpaper on the lock screen. Details are in the settings.")
                SidebarSwitchRow(isOn: Binding(
                    get: { library.randomWallpaperEnabled },
                    set: { library.setRandomWallpaperEnabled($0) }
                )) {
                    Label("Random Wallpaper", systemImage: "shuffle")
                }
                .help("Change to a random wallpaper while the desktop is covered. Set the delay in Desktop settings.")
                UpscaleModePicker(library: library, stacked: true)
                BossKeySidebarControls(library: library)
                Button {
                    library.exportDebugCapture()
                } label: {
                    Label("Export Capture…", systemImage: "camera")
                }
                .buttonStyle(.plain)
                .disabled(library.activeWallpaperID == nil)
                .help("Save a full-size PNG of the active Spine wallpaper, including debug overlays.")
            }
            .labelStyle(SidebarRowLabelStyle())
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

    private var inspectedWallpaper: Wallpaper? {
        library.wallpapers.first { $0.id == inspectedID }
    }

    private var detail: some View {
        HStack(spacing: 0) {
            gallery
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let wallpaper = inspectedWallpaper {
                Divider()
                inspector(for: wallpaper)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: inspectedID)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
    }

    @ViewBuilder
    private var gallery: some View {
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

    /// A slim status strip that only appears while there is something to report. On a narrow window the
    /// notices move to their own line so the playback bar keeps the full width.
    @ViewBuilder
    private var statusBar: some View {
        let showsUpscale = library.spineUpscaleStatus != .off
        if showsUpscale || library.spineInteractionEnabled || library.activeWallpaperID != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    upscaleStatus.fixedSize(horizontal: true, vertical: false)
                    playbackBar.frame(minWidth: 260, maxWidth: .infinity)
                    interactionHint.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if showsUpscale || library.spineInteractionEnabled {
                        HStack(spacing: 16) {
                            upscaleStatus
                            Spacer(minLength: 0)
                            interactionHint
                        }
                    }
                    playbackBar
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private var upscaleStatus: some View {
        SpineUpscaleStatusLabel(status: library.spineUpscaleStatus)
    }

    private var playbackBar: some View {
        PlaybackBar(
            clock: library.playbackClock,
            seek: { library.seekPlayback(to: $0) },
            setPaused: { library.setPlaybackPaused($0) }
        )
    }

    @ViewBuilder
    private var interactionHint: some View {
        if library.spineInteractionEnabled {
            Label(
                library.isSpineDragging ? "Dragging" : "Hold and drag on the desktop",
                systemImage: library.isSpineDragging ? "hand.draw.fill" : "hand.draw"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func tile(for wallpaper: Wallpaper) -> WallpaperTile {
        let preview: () async -> NSView? = { await library.spinePreviewView(for: wallpaper) }
        let thumbnail: () async -> NSImage? = { await library.spineThumbnail(for: wallpaper) }
        let releasePreview: () -> Void = { library.releaseSpinePreview(for: wallpaper) }
        return WallpaperTile(
            wallpaper: wallpaper,
            isActive: library.activeWallpaperID == wallpaper.id,
            url: wallpaper.kind == .video ? library.resolvedURL(for: wallpaper) : nil,
            kind: wallpaper.kind,
            spinePreview: preview,
            spineThumbnail: thumbnail,
            thumbnailGeneration: library.thumbnailGeneration,
            releaseSpinePreview: releasePreview,
            desktopTime: { library.desktopPlaybackTime(for: wallpaper) },
            syncSpinePreview: { library.syncPreviewToDesktop($0, wallpaper: wallpaper) },
            isInspected: inspectedID == wallpaper.id,
            toggleInspector: { inspectedID = inspectedID == wallpaper.id ? nil : wallpaper.id },
            apply: { library.apply(wallpaper) },
            remove: {
                if inspectedID == wallpaper.id { inspectedID = nil }
                library.remove(wallpaper)
            }
        )
    }

    private func inspector(for wallpaper: Wallpaper) -> some View {
        WallpaperInspector(
            wallpaper: wallpaper,
            interactionProfileDetails: { library.interactionProfileDetails(for: wallpaper) },
            sourceFiles: { library.sourceFiles(for: wallpaper) },
            updateAnimation: { library.updateSpineAnimation(for: wallpaper, animation: $0) },
            updatePlacement: { animation, scale, offsetX, offsetY in
                library.updateSpinePlacement(
                    for: wallpaper, animation: animation, scale: scale, offsetX: offsetX, offsetY: offsetY
                )
            },
            updateSettings: { library.updateSettings(for: wallpaper, audioEnabled: $0, subtitlesEnabled: $1) },
            updateVideoFit: { library.updateVideoFit(for: wallpaper, fit: $0) },
            close: { inspectedID = nil }
        )
        .id(wallpaper.id)
        .frame(width: 300)
        .transition(.move(edge: .trailing).combined(with: .opacity))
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
    let spinePreview: () async -> NSView?
    let spineThumbnail: () async -> NSImage?
    let thumbnailGeneration: Int
    let releaseSpinePreview: () -> Void
    let desktopTime: () -> Double?
    let syncSpinePreview: (NSView) -> Void
    let isInspected: Bool
    let toggleInspector: () -> Void
    let apply: () -> Void
    let remove: () -> Void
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
                        toggleInspector()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(isInspected ? Color.accentColor : Color.secondary)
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
        }
        .contextMenu {
            Button("Apply", action: apply).disabled(isActive)
            if kind.isSpine || kind == .video {
                Button(isInspected ? "Hide Adjustments" : "Adjust…", action: toggleInspector)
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
    }

    private var borderColor: Color {
        if isActive { return .accentColor }
        return isInspected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.1)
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
                let placement = wallpaper.spinePlacement(for: wallpaper.selectedSpineAnimation)
                return SpinePlacement(scale: placement.scale, offsetX: placement.offsetX, offsetY: placement.offsetY)
            }(),
            spineAnimation: wallpaper.selectedSpineAnimation,
            desktopTime: desktopTime,
            syncSpinePreview: syncSpinePreview
        )
        .aspectRatio(16 / 10, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.black.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    borderColor,
                    lineWidth: isActive ? 2.5 : (isInspected ? 2 : 1)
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
}
