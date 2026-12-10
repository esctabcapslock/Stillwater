import SwiftUI

@main
struct StillwaterApp: App {
    @StateObject private var library = WallpaperLibrary()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup {
            LibraryView(library: library)
                .frame(minWidth: 780, minHeight: 440)
                .onAppear {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    library.startIfNeeded()
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Wallpaper…") {
                    library.importWallpaper()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
        Settings {
            SettingsView(library: library)
        }
    }
}
