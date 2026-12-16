import CoreML
import Metal
import StillwaterSpineMetal
import SwiftUI

/// User-facing Spine rendering options, persisted in `UserDefaults`.
enum SpineRenderingSettings {
    static let antialiasingKey = "Stillwater.spineAntialiasing"
    static let upscaleModeKey = "Stillwater.spineUpscaleMode"
    static let computeUnitsKey = "Stillwater.spineUpscaleComputeUnits"
    static let frameRateKey = "Stillwater.spineFrameRate"
    static let batchSizeKey = "Stillwater.spineUpscaleBatchSize"
    static let progressiveKey = "Stillwater.spineUpscaleProgressive"
    static let batchSizes = [1, 2, 4, 8]
    static let coverageLimitKey = "Stillwater.spineCoverageLimit"
    static let coverageThresholdKey = "Stillwater.spineCoverageThreshold"
    static let coverageFrameRateKey = "Stillwater.spineCoverageFrameRate"
    static let frameRates = [15, 24, 30, 60]

    static var antialiasingEnabled: Bool {
        UserDefaults.standard.bool(forKey: antialiasingKey)
    }

    static var upscaleMode: SpineUpscaleMode {
        SpineUpscaleMode(rawValue: UserDefaults.standard.string(forKey: upscaleModeKey) ?? "") ?? .off
    }

    /// Maximum frames per second for Spine rendering; lower values use less CPU and GPU.
    static var frameRate: Int {
        let value = UserDefaults.standard.integer(forKey: frameRateKey)
        return frameRates.contains(value) ? value : 30
    }

    static var upscaleComputeUnits: SpineUpscaleComputeUnits {
        SpineUpscaleComputeUnits(rawValue: UserDefaults.standard.string(forKey: computeUnitsKey) ?? "")
            ?? .neuralEngine
    }

    /// How many tiles one Core ML call processes. Larger batches cut per-call overhead and use more memory.
    static var upscaleBatchSize: Int {
        let value = UserDefaults.standard.integer(forKey: batchSizeKey)
        return batchSizes.contains(value) ? value : 4
    }

    /// Whether the desktop swaps in each model-upscaled page as soon as it finishes.
    static var upscaleProgressive: Bool {
        UserDefaults.standard.object(forKey: progressiveKey) as? Bool ?? true
    }

    /// Whether the frame rate drops while other windows cover most of the wallpaper.
    static var coverageLimitEnabled: Bool {
        UserDefaults.standard.object(forKey: coverageLimitKey) as? Bool ?? true
    }

    /// Percentage of the screen that must be covered before the frame rate is limited (default 90).
    static var coverageThreshold: Int {
        let value = UserDefaults.standard.integer(forKey: coverageThresholdKey)
        return value == 0 ? 90 : min(max(value, 1), 100)
    }

    /// Frame rate used while covered (default 10).
    static var coverageFrameRate: Int {
        let value = UserDefaults.standard.integer(forKey: coverageFrameRateKey)
        return value == 0 ? 10 : min(max(value, 1), 60)
    }

    /// The MSAA sample count to request, or 1 when anti-aliasing is off or unsupported.
    static func sampleCount(for device: MTLDevice? = MTLCreateSystemDefaultDevice()) -> Int {
        guard antialiasingEnabled, let device else { return 1 }
        return [4, 2].first { device.supportsTextureSampleCount($0) } ?? 1
    }

    /// A view for a character or background layer with the current anti-aliasing and frame rate settings.
    /// Every Spine runtime version builds its views here so all of them follow the same settings.
    @MainActor
    static func makeView(controller: SpineFrameDriver) throws -> SpineMetalView {
        let view = try SpineMetalView(controller: controller)
        view.framebufferOnly = false
        view.sampleCount = sampleCount(for: view.device)
        view.preferredFramesPerSecond = frameRate
        return view
    }
}

/// How atlas pages are enlarged before rendering.
enum SpineUpscaleMode: Hashable {
    case off
    case lanczos(Int)
    case model(String)

    init?(rawValue: String) {
        switch rawValue {
        case "off": self = .off
        case "lanczos2": self = .lanczos(2)
        case "lanczos4": self = .lanczos(4)
        default:
            guard rawValue.hasPrefix("model:") else { return nil }
            self = .model(String(rawValue.dropFirst("model:".count)))
        }
    }

    var rawValue: String {
        switch self {
        case .off: "off"
        case let .lanczos(factor): "lanczos\(factor)"
        case let .model(id): "model:\(id)"
        }
    }

    /// Pixel multiplier for atlas pages. Models are natively 4x and are used as-is.
    var factor: Int {
        switch self {
        case .off: 1
        case let .lanczos(factor): factor
        case .model: CoreMLTileUpscaler.scale
        }
    }
}

/// Which processors Core ML may use for model upscaling.
enum SpineUpscaleComputeUnits: String, CaseIterable, Identifiable {
    case cpu
    case gpu
    case neuralEngine
    case automatic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .neuralEngine: "Neural Engine"
        case .automatic: "Automatic (all)"
        }
    }

    var mlComputeUnits: MLComputeUnits {
        switch self {
        case .cpu: .cpuOnly
        case .gpu: .cpuAndGPU
        case .neuralEngine: .cpuAndNeuralEngine
        case .automatic: .all
        }
    }
}

extension SpineUpscaleMode {
    var displayName: String {
        switch self {
        case .off: "Off"
        case let .lanczos(factor): "Lanczos \(factor)x"
        case let .model(id): UpscaleModelCatalog.model(id: id).map { "\($0.name) (4x)" } ?? id
        }
    }
}

/// Whether the desktop wallpaper is currently showing upscaled atlas pages.
enum SpineUpscaleStatus: Equatable {
    case off
    case processing(name: String, fraction: Double, startedAt: Date)
    case applied(String)
    case failed(String)
}

/// One-line status shown in the library header and in settings.
struct SpineUpscaleStatusLabel: View {
    let status: SpineUpscaleStatus

    var body: some View {
        switch status {
        case .off:
            EmptyView()
        case let .processing(name, fraction, startedAt):
            HStack(spacing: 8) {
                ProgressView(value: fraction).frame(width: 120)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(progressText(
                        name: name, fraction: fraction, elapsed: context.date.timeIntervalSince(startedAt)
                    ))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case let .applied(name):
            Label("Upscaled: \(name)", systemImage: "checkmark.seal.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed:
            Label("Upscaling failed · original resolution", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}

private func progressText(name: String, fraction: Double, elapsed: TimeInterval) -> String {
    var text = "Upscaling \(name): \(Int(fraction * 100))% · \(formattedDuration(elapsed)) elapsed"
    // The estimate is unreliable until a few percent are done.
    if fraction > 0.03, fraction < 1 {
        text += " · \(formattedDuration(elapsed / fraction * (1 - fraction))) left"
    }
    return text
}

/// Formats seconds as "14s", "1m 2s", or "1h 5m".
func formattedDuration(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    if total < 60 { return "\(total)s" }
    if total < 3600 { return "\(total / 60)m \(total % 60)s" }
    return "\(total / 3600)h \((total % 3600) / 60)m"
}

struct SettingsView: View {
    @ObservedObject var library: WallpaperLibrary

    var body: some View {
        TabView {
            Form {
                Picker("Random wallpaper delay", selection: Binding(
                    get: { library.randomWallpaperDelay },
                    set: { library.setRandomWallpaperDelay($0) }
                )) {
                    ForEach(WallpaperLibrary.randomWallpaperDelays, id: \.self) { seconds in
                        if seconds == 0 {
                            Text("Immediately").tag(seconds)
                        } else {
                            Text(Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds])))
                                .tag(seconds)
                        }
                    }
                }
                Text("The delay starts when the wallpaper is hidden or at least 90% covered on every display.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .tabItem { Label("Desktop", systemImage: "desktopcomputer") }
            SpineSettingsView(library: library)
                .tabItem { Label("Spine", systemImage: "figure.arms.open") }
            SoundSettingsView(library: library)
                .tabItem { Label("Sound", systemImage: "speaker.wave.2") }
            DebugSettingsView(library: library)
                .tabItem { Label("Debug", systemImage: "ladybug") }
            BossKeySettingsView(library: library)
                .tabItem { Label("Boss Key", systemImage: "eye.slash") }
            LockScreenSettingsView(library: library)
                .tabItem { Label("Lock Screen", systemImage: "lock.display") }
        }
        .frame(width: 460)
    }
}

/// The upscaling choice: off, a Lanczos factor, or an installed model. Used in the sidebar and the settings.
struct UpscaleModePicker: View {
    @ObservedObject var library: WallpaperLibrary
    @ObservedObject private var modelStore = UpscaleModelStore.shared
    /// In the sidebar the title sits above a picker that spans the row; in the settings they share a line.
    var stacked = false

    var body: some View {
        if stacked {
            HStack {
                Label("Upscaling", systemImage: "arrow.up.left.and.arrow.down.right")
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Menu {
                    picker.labelsHidden().pickerStyle(.inline)
                } label: {
                    HStack(spacing: 2) {
                        Text(currentTitle).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 110, alignment: .trailing)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .help(helpText)
        } else {
            picker
                .help(helpText)
        }
    }

    /// The name of the current choice, as the menu shows it.
    private var currentTitle: String {
        switch library.spineUpscaleMode {
        case .off: String(localized: "Off")
        case let .lanczos(factor): "Lanczos \(factor)x"
        case let .model(id): UpscaleModelCatalog.models.first { $0.id == id }?.name ?? id
        }
    }

    private var helpText: LocalizedStringKey {
        "Sharpen the pages of Spine wallpapers. The models and the other options are in the settings."
    }

    private var picker: some View {
        Picker(selection: Binding(
            get: { library.spineUpscaleMode },
            set: { library.setSpineUpscaleMode($0) }
        )) {
            Text("Off").tag(SpineUpscaleMode.off)
            Text("Lanczos 2x").tag(SpineUpscaleMode.lanczos(2))
            Text("Lanczos 4x").tag(SpineUpscaleMode.lanczos(4))
            ForEach(UpscaleModelCatalog.models.filter { modelStore.isInstalled($0) }) { model in
                Text("\(model.name) (4x)").tag(SpineUpscaleMode.model(model.id))
            }
        } label: {
            Text("Upscaling")
        }
    }
}

private struct SpineSettingsView: View {
    @ObservedObject var library: WallpaperLibrary
    @ObservedObject private var modelStore = UpscaleModelStore.shared
    @State private var thumbnailSize = SpineThumbnailStore.sizeDescription()

    var body: some View {
        Form {
            Section {
                Toggle("Smooth edges (MSAA)", isOn: Binding(
                    get: { library.spineAntialiasingEnabled },
                    set: { library.setSpineAntialiasingEnabled($0) }
                ))
                Text("Anti-aliases mesh outlines to remove jagged edges. Uses more GPU memory.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                UpscaleModePicker(library: library)
                Picker("Model processor", selection: Binding(
                    get: { library.spineUpscaleComputeUnits },
                    set: { library.setSpineUpscaleComputeUnits($0) }
                )) {
                    ForEach(SpineUpscaleComputeUnits.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Tiles per batch", selection: Binding(
                    get: { library.spineUpscaleBatchSize },
                    set: { library.setSpineUpscaleBatchSize($0) }
                )) {
                    ForEach(SpineRenderingSettings.batchSizes, id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Show each page as it finishes", isOn: Binding(
                    get: { library.spineUpscaleProgressive },
                    set: { library.setSpineUpscaleProgressive($0) }
                ))
                SpineUpscaleStatusLabel(status: library.spineUpscaleStatus)
                Text(
                    "Batches send several tiles to the model at once; larger values may be faster but use more "
                        + "memory. Showing pages early reloads the wallpaper after each page of a multi-page "
                        + "atlas, with pages still waiting shown at plain 4x enlargement."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Text(
                    "Resizes atlas pages each time the wallpaper is applied and keeps nothing between launches. "
                        + "Sharper on large displays; larger factors take longer to apply. "
                        + "2x uses about 4x the texture memory and 4x uses about 16x, so prefer 2x unless needed. "
                        + "Models always render at 4x."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section("Performance") {
                Picker("Frame rate", selection: Binding(
                    get: { library.spineFrameRate },
                    set: { library.setSpineFrameRate($0) }
                )) {
                    ForEach(SpineRenderingSettings.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle("Limit frame rate while covered", isOn: Binding(
                    get: { library.spineCoverageLimitEnabled },
                    set: { library.setSpineCoverageLimitEnabled($0) }
                ))
                HStack {
                    Text("When windows cover")
                    TextField("", value: Binding(
                        get: { library.spineCoverageThreshold },
                        set: { library.setSpineCoverageThreshold($0) }
                    ), format: .number)
                        .frame(width: 48)
                        .multilineTextAlignment(.trailing)
                    Text("% limit to")
                    TextField("", value: Binding(
                        get: { library.spineCoverageFrameRate },
                        set: { library.setSpineCoverageFrameRate($0) }
                    ), format: .number)
                        .frame(width: 40)
                        .multilineTextAlignment(.trailing)
                    Text("fps")
                }
                .disabled(!library.spineCoverageLimitEnabled)
                Text(
                    "Lower frame rates use less CPU and GPU. Rendering pauses when the wallpaper is fully hidden; "
                        + "the covered share is checked every 2 seconds."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section("Thumbnails") {
                HStack {
                    Text("Stored thumbnails: \(thumbnailSize)")
                    Spacer()
                    Button("Reset Thumbnails") {
                        library.resetSpineThumbnails()
                        thumbnailSize = SpineThumbnailStore.sizeDescription()
                    }
                }
                Text("Library tiles show a small saved image. Hover a tile to see the live animation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Upscaling models") {
                ForEach(UpscaleModelCatalog.models) { model in
                    UpscaleModelRow(model: model, store: modelStore)
                }
                Text(
                    "Models run on the processor chosen above (Neural Engine by default). "
                        + "Files are downloaded once and checked against a fixed hash. "
                        + "Each model keeps its license text beside the files; see the Licenses section of README.md."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Text("Models: \(modelStore.totalSizeDescription())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

private struct UpscaleModelRow: View {
    let model: UpscaleModel
    @ObservedObject var store: UpscaleModelStore

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                Text("\(model.approximateSize) · \(model.license)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if case let .failed(message) = store.state(for: model) {
                    Text(message).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if store.state(for: model) == .working {
                ProgressView().controlSize(.small)
            } else if store.isInstalled(model) {
                Button("Remove") { store.remove(model) }
            } else {
                Button("Download") { store.install(model) }
            }
        }
    }
}

/// Settings tab for the tools that help find problems.
struct DebugSettingsView: View {
    @ObservedObject var library: WallpaperLibrary

    var body: some View {
        Form {
            Section {
                Toggle("Debug overlay", isOn: Binding(
                    get: { library.spineDebugMode },
                    set: { library.setSpineDebugMode($0) }
                ))
                Text("Shows the outlines of interaction areas and the tracking targets on the desktop.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
