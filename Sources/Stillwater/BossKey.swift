import Carbon.HIToolbox
import SwiftUI

/// The boss key: one shortcut that hides the wallpaper and the lock screen video, so the plain system wallpaper
/// shows, and brings them back on the next press.
enum BossKeySettings {
    struct Shortcut: Equatable {
        var keyCode: UInt32
        /// Carbon modifier flags.
        var modifiers: UInt32
        /// What the key shows, such as `B`.
        var keyName: String

        var title: String {
            var text = ""
            if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
            if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
            if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
            if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
            return text + keyName
        }

        static let standard = Shortcut(
            keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey | cmdKey), keyName: "B"
        )

        /// A key press as a shortcut. It needs a modifier, or typing would trigger it.
        init?(event: NSEvent) {
            var flags: UInt32 = 0
            if event.modifierFlags.contains(.control) { flags |= UInt32(controlKey) }
            if event.modifierFlags.contains(.option) { flags |= UInt32(optionKey) }
            if event.modifierFlags.contains(.shift) { flags |= UInt32(shiftKey) }
            if event.modifierFlags.contains(.command) { flags |= UInt32(cmdKey) }
            guard flags != 0, let name = event.charactersIgnoringModifiers?.uppercased(), !name.isEmpty
            else { return nil }
            keyCode = UInt32(event.keyCode)
            modifiers = flags
            keyName = name
        }

        init(keyCode: UInt32, modifiers: UInt32, keyName: String) {
            self.keyCode = keyCode
            self.modifiers = modifiers
            self.keyName = keyName
        }
    }

    static let enabledKey = "Stillwater.bossKeyEnabled"
    private static let shortcutKey = "Stillwater.bossKeyShortcut"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var shortcut: Shortcut {
        get {
            guard let stored = UserDefaults.standard.dictionary(forKey: shortcutKey),
                  let code = stored["keyCode"] as? Int, let modifiers = stored["modifiers"] as? Int,
                  let name = stored["keyName"] as? String
            else { return .standard }
            return Shortcut(keyCode: UInt32(code), modifiers: UInt32(modifiers), keyName: name)
        }
        set {
            UserDefaults.standard.set(
                ["keyCode": Int(newValue.keyCode), "modifiers": Int(newValue.modifiers), "keyName": newValue.keyName],
                forKey: shortcutKey
            )
        }
    }
}

/// Registers a system-wide shortcut. It needs no permission and works while another app is in front.
@MainActor
final class BossKeyMonitor {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let onPress: () -> Void

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
    }

    func register(_ shortcut: BossKeySettings.Shortcut) {
        unregister()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let monitor = Unmanaged<BossKeyMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { MainActor.assumeIsolated { monitor.onPress() } }
            return noErr
        }, 1, &spec, context, &handler)
        let id = EventHotKeyID(signature: OSType(0x5354_4C57), id: 1)
        RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}

extension WallpaperLibrary {
    func setBossKeyEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: BossKeySettings.enabledKey)
        refreshBossKey()
    }

    func setBossKeyShortcut(_ shortcut: BossKeySettings.Shortcut) {
        BossKeySettings.shortcut = shortcut
        objectWillChange.send()
        refreshBossKey()
    }

    /// Registers or removes the shortcut to match the settings. Turning the option off also ends boss mode.
    func refreshBossKey() {
        if BossKeySettings.isEnabled {
            bossKeyMonitor.register(BossKeySettings.shortcut)
        } else {
            bossKeyMonitor.unregister()
            if isBossKeyActive { setBossKeyActive(false) }
        }
    }

    /// Choosing a wallpaper shows it, so boss mode ends.
    func endBossKeyBeforeApplying() {
        guard isBossKeyActive else { return }
        isBossKeyActive = false
        desktopManager.setHiddenByBossKey(false)
        NSApp.unhideWithoutActivation()
    }

    func toggleBossKey() {
        setBossKeyActive(!isBossKeyActive)
    }

    func setBossKeyActive(_ active: Bool) {
        guard active != isBossKeyActive else { return }
        isBossKeyActive = active
        desktopManager.setHiddenByBossKey(active)
        if active {
            NSApp.hide(nil)
            stopLockScreen(enabled: lockScreenVideoEnabled)
        } else {
            NSApp.unhideWithoutActivation()
            syncLockScreen()
        }
    }
}

/// The boss key switch for the sidebar. The shortcut is chosen in the settings.
struct BossKeySidebarControls: View {
    @ObservedObject var library: WallpaperLibrary
    @State private var enabled = BossKeySettings.isEnabled

    var body: some View {
        SidebarSwitchRow(isOn: Binding(
            get: { enabled },
            set: {
                enabled = $0
                library.setBossKeyEnabled($0)
            }
        ), detail: BossKeySettings.shortcut.title) {
            Label("Boss Key", systemImage: "eye.slash")
        }
        .help(
            "Hide the wallpaper, its sound and the lock screen video with a shortcut. "
                + "Press it again to bring them back. Change the shortcut in the settings."
        )
    }
}

/// Settings tab where the person types the shortcut.
struct BossKeySettingsView: View {
    @ObservedObject var library: WallpaperLibrary
    @State private var shortcut = BossKeySettings.shortcut
    @State private var isRecording = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    HStack {
                        Text(verbatim: isRecording ? String(localized: "Type the shortcut…") : shortcut.title)
                            .monospaced()
                            .lineLimit(1)
                            .fixedSize()
                        Button(isRecording ? "Cancel" : "Change") { isRecording.toggle() }
                        Button("Reset") { choose(.standard) }
                            .disabled(shortcut == .standard)
                    }
                }
                Text(
                    "Press the new shortcut while recording. It needs at least one of ⌃ ⌥ ⇧ ⌘. "
                        + "Turn the boss key on in the sidebar."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .background(ShortcutRecorder(isRecording: $isRecording) { choose($0) })
    }

    private func choose(_ new: BossKeySettings.Shortcut) {
        shortcut = new
        isRecording = false
        library.setBossKeyShortcut(new)
    }
}

/// Catches the next key press with a modifier while `isRecording` is true.
private struct ShortcutRecorder: NSViewRepresentable {
    @Binding var isRecording: Bool
    let onRecord: (BossKeySettings.Shortcut) -> Void

    func makeNSView(context _: Context) -> RecorderView { RecorderView() }

    func updateNSView(_ view: RecorderView, context _: Context) {
        view.onRecord = onRecord
        view.setRecording(isRecording) { isRecording = false }
    }

    final class RecorderView: NSView {
        var onRecord: ((BossKeySettings.Shortcut) -> Void)?
        private var monitor: Any?

        func setRecording(_ recording: Bool, stop: @escaping () -> Void) {
            if recording, monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    if event.keyCode == UInt16(kVK_Escape) {
                        DispatchQueue.main.async(execute: stop)
                    } else if let shortcut = BossKeySettings.Shortcut(event: event) {
                        DispatchQueue.main.async { self?.onRecord?(shortcut) }
                    }
                    return nil
                }
            } else if !recording, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

/// The switch for all sound, at the top of the sidebar's desktop section.
struct AllSoundsSwitch: View {
    @State private var enabled = SoundSettings.allSoundsEnabled

    var body: some View {
        SidebarSwitchRow(isOn: Binding(
            get: { enabled },
            set: {
                enabled = $0
                SoundSettings.setAllSoundsEnabled($0)
            }
        )) {
            Label("Sound", systemImage: enabled ? "speaker.wave.2" : "speaker.slash")
        }
        .help("Turn off every sound: videos and the sounds of Spine wallpapers.")
    }
}

/// Gives every sidebar row an icon of the same width, so the titles line up.
struct SidebarRowLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
    }
}

/// A sidebar row with the title on the left and an on/off switch on the right.
struct SidebarSwitchRow<Title: View>: View {
    @Binding var isOn: Bool
    var detail: String?
    @ViewBuilder let title: () -> Title

    var body: some View {
        HStack(spacing: 6) {
            title()
            Spacer(minLength: 4)
            if let detail {
                Text(verbatim: detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }
}
