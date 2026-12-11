import Spine
import SpineiOS
import SwiftUI

/// Brings the library window back when the Dock icon is clicked. The wallpaper windows count as visible
/// windows, so macOS would otherwise treat the click as "nothing to reopen".
final class StillwaterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        !Self.showLibraryWindow()
    }

    /// Opens a new library window; set by the scene because only SwiftUI can create one.
    static var openLibraryWindow: (() -> Void)?

    /// Shows the library window, opening a new one when it was closed. Returns false when it cannot.
    @discardableResult
    static func showLibraryWindow() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeKey && $0.level == .normal }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return true
        }
        guard let open = openLibraryWindow else { return false }
        open()
        return true
    }
}

/// Hands the scene's `openWindow` action to the app delegate.
private struct LibraryWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear { StillwaterAppDelegate.openLibraryWindow = { openWindow(id: "library") } }
    }
}

@main
struct StillwaterApp: App {
    @NSApplicationDelegateAdaptor(StillwaterAppDelegate.self) private var appDelegate
    @StateObject private var library = WallpaperLibrary()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        SpineBlending.linear = true
        SpineiOSBlending.linear = true
    }

    var body: some Scene {
        WindowGroup(id: "library") {
            LibraryView(library: library)
                .modifier(LibraryWindowOpener())
                .frame(minWidth: 820, minHeight: 480)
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
            CommandGroup(after: .windowArrangement) {
                Button("Show Library") { StillwaterAppDelegate.showLibraryWindow() }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
        Settings {
            SettingsView(library: library)
        }
    }
}
