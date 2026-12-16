import SwiftUI

/// The switch and volume of each audio type. The types come from the interaction file of the active wallpaper;
/// the values are remembered by type id, so wallpapers that use the same id share them.
enum SoundSettings {
    static let changedNotification = Notification.Name("Stillwater.soundSettingsChanged")

    /// The switch for all sound in the app. A sound plays only when this and its own switches are on.
    static var allSoundsEnabled: Bool {
        UserDefaults.standard.object(forKey: "Stillwater.sound.all") as? Bool ?? true
    }

    static func setAllSoundsEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "Stillwater.sound.all")
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    private static func key(_ id: String, _ name: String) -> String { "Stillwater.sound.\(id).\(name)" }

    static func isEnabled(_ type: AudioTypeDefinition) -> Bool {
        UserDefaults.standard.object(forKey: key(type.id, "enabled")) as? Bool ?? type.enabled
    }

    /// 0 to 1.
    static func volume(_ type: AudioTypeDefinition) -> Double {
        let stored = UserDefaults.standard.object(forKey: key(type.id, "volume")) as? Double
        return min(1, max(0, stored ?? type.volume))
    }

    static func setEnabled(_ enabled: Bool, for type: AudioTypeDefinition) {
        UserDefaults.standard.set(enabled, forKey: key(type.id, "enabled"))
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }

    static func setVolume(_ volume: Double, for type: AudioTypeDefinition) {
        UserDefaults.standard.set(min(1, max(0, volume)), forKey: key(type.id, "volume"))
        NotificationCenter.default.post(name: changedNotification, object: nil)
    }
}

/// Settings tab for the sounds of the active wallpaper. Its rows are the audio types the wallpaper's file defines.
struct SoundSettingsView: View {
    @ObservedObject var library: WallpaperLibrary
    var body: some View {
        // Read on every update, so the list follows the active wallpaper without needing a reopen.
        let types = library.audioTypesOfActiveWallpaper()
        return Form {
            Section {
                if types.isEmpty {
                    Text("The active wallpaper has no sounds.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(types) { TypeRow(type: $0) }
                }
            }
            Section {
                Text(
                    "The kinds of sound come from the interaction file of the active wallpaper. They play on the "
                        + "desktop only: previews and the lock screen stay silent."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private struct TypeRow: View {
        let type: AudioTypeDefinition
        @State private var enabled = true
        @State private var volume = 1.0

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(
                    get: { enabled },
                    set: {
                        enabled = $0
                        SoundSettings.setEnabled($0, for: type)
                    }
                )) { Text(verbatim: type.title) }
                HStack {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { volume },
                        set: {
                            volume = $0
                            SoundSettings.setVolume($0, for: type)
                        }
                    ), in: 0 ... 1)
                        .disabled(!enabled)
                    Text("\(Int(volume * 100)) %")
                        .font(.caption.monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                }
            }
            .onAppear {
                enabled = SoundSettings.isEnabled(type)
                volume = SoundSettings.volume(type)
            }
        }
    }
}
