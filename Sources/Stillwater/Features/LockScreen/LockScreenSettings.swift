import SwiftUI

/// Settings tab for showing the active video wallpaper on the lock screen.
struct LockScreenSettingsView: View {
    @ObservedObject var library: WallpaperLibrary

    var body: some View {
        Form {
            Section {
                Toggle("Play the video wallpaper on the lock screen", isOn: Binding(
                    get: { library.lockScreenVideoEnabled },
                    set: { library.setLockScreenVideoEnabled($0) }
                ))
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Wallpaper Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Text(
                    "Encodes the active wallpaper and adds it to System Settings > Wallpaper as "
                        + "\"Stillwater\". Choose it there to see it on the lock screen. A Spine wallpaper becomes a "
                        + "short loop of its selected animation on a black background, without interaction."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section {
                Text(
                    "Experimental. This uses undocumented system files and restarts the wallpaper service, "
                        + "so a macOS update can break it. Turning it off removes everything it added."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch library.lockScreenStatus {
        case .off:
            String(localized: "Off")
        case let .preparing(fraction, remaining):
            preparingText(fraction: fraction, remaining: remaining)
        case let .ready(info):
            readyText(info)
        case .waitingForUpscale:
            String(localized: "Waiting for upscaling to finish…")
        case .noWallpaper:
            String(localized: "No wallpaper is active.")
        case let .failed(message):
            String(localized: "Failed: \(message)")
        }
    }

    private func preparingText(fraction: Double, remaining: TimeInterval?) -> String {
        let percent = Int(fraction * 100)
        guard let remaining else { return String(localized: "Encoding the video… \(percent)%") }
        let time = formattedDuration(remaining)
        return String(localized: "Encoding the video… \(percent)% · about \(time) left")
    }

    private func readyText(_ info: LockScreenVideoInfo) -> String {
        let size = Self.sizeText(info.fileSize)
        let hint = String(localized: "Choose Stillwater in System Settings > Wallpaper.")
        return String(localized: "Ready · \(size) · \(info.width)×\(info.height). \(hint)")
    }

    private static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
