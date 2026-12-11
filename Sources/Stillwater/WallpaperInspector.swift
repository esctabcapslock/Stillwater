import SwiftUI

/// Trailing panel for adjusting the selected wallpaper. It sits beside the grid so the card stays visible.
struct WallpaperInspector: View {
    let wallpaper: Wallpaper
    let interactionProfileDetails: () -> (details: InteractionProfileDetails?, error: String?)
    let sourceFiles: () -> [WallpaperSourceFile]
    let updateAnimation: (String) -> Void
    let updatePlacement: (String, Double, Double, Double) -> Void
    let updateSettings: (Bool?, Bool?) -> Void
    let updateVideoFit: (VideoFit) -> Void
    let close: () -> Void

    @State private var scale = 1.0
    @State private var offsetX = 0.0
    @State private var offsetY = 0.0
    @State private var selectedAnimation = ""
    @State private var showInteractionDetails = false
    @State private var currentInteractionDetails: InteractionProfileDetails?
    @State private var interactionDetailsError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if wallpaper.kind == .video {
                        videoSettings
                    } else {
                        spineSettings
                    }
                    Divider()
                    WallpaperSourceSection(files: sourceFiles())
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.bar)
        .onAppear {
            selectedAnimation = wallpaper.selectedSpineAnimation
            loadPlacement(for: selectedAnimation)
        }
        .sheet(isPresented: $showInteractionDetails) {
            InteractionProfileDetailsSheet(details: currentInteractionDetails, error: interactionDetailsError)
                .frame(minWidth: 380, minHeight: 320)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(wallpaper.title).font(.headline).lineLimit(1)
                Text("Adjustments").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help("Close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var videoSettings: some View {
        Picker("Fit", selection: Binding(
            get: { wallpaper.videoFit },
            set: { updateVideoFit($0) }
        )) {
            ForEach(VideoFit.allCases) { Text($0.title).tag($0) }
        }
        Text(wallpaper.videoFit.detail)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        Divider()
        Toggle("Play sound", isOn: Binding(
            get: { wallpaper.audioEnabled },
            set: { updateSettings($0, nil) }
        ))
        Toggle("Show subtitles", isOn: Binding(
            get: { wallpaper.subtitlesEnabled },
            set: { updateSettings(nil, $0) }
        ))
    }

    @ViewBuilder
    private var spineSettings: some View {
        if !wallpaper.spineAnimations.isEmpty {
            Picker("Animation", selection: Binding(
                get: { selectedAnimation },
                set: { animation in
                    selectedAnimation = animation
                    loadPlacement(for: animation)
                    updateAnimation(animation)
                }
            )) {
                ForEach(wallpaper.spineAnimations) { animation in
                    Text(String(format: "%@ \u{00B7} %.1f s", animation.name, animation.duration)).tag(animation.name)
                }
            }
        }
        slider("Scale", value: $scale, range: 0.25 ... 2.5, format: "%.2f\u{00D7}")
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
            wallpaper.spineInteractionTargetBone.map { "Mouse drag moves \($0)" } ?? "No drag target in this skeleton",
            systemImage: wallpaper.spineInteractionTargetBone == nil ? "cursorarrow" : "hand.draw"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        if wallpaper.kind == .interactionSpine {
            Button {
                let result = interactionProfileDetails()
                currentInteractionDetails = result.details
                interactionDetailsError = result.error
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
        let placement = wallpaper.spinePlacement(for: animation)
        scale = placement.scale
        offsetX = placement.offsetX
        offsetY = placement.offsetY
    }

    private func persistPlacement() {
        guard !selectedAnimation.isEmpty else { return }
        updatePlacement(selectedAnimation, scale, offsetX, offsetY)
    }
}
