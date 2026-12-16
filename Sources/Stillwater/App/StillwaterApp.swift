import SwiftUI

extension NSImage {
    /// The app icon bundled as a resource, or nil when the resource is missing.
    static let stillwaterIcon: NSImage? = Bundle.module.url(forResource: "AppIcon", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}

/// Brings the library window back when the Dock icon is clicked. The wallpaper windows count as visible
/// windows, so macOS would otherwise treat the click as "nothing to reopen".
final class StillwaterAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        !Self.showLibraryWindow()
    }

    /// Opens a new library window; set by the scene because only SwiftUI can create one.
    static var openLibraryWindow: (() -> Void)?

    /// The window that hosts the library view. It is weak because SwiftUI releases the window when it is
    /// closed. Other windows, such as the settings window, stay alive after closing and must not be picked.
    weak static var libraryWindow: NSWindow?

    /// Shows the library window, opening a new one when it was closed. Returns false when it cannot.
    @discardableResult
    static func showLibraryWindow() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if let window = libraryWindow, window.isVisible || window.isMiniaturized {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            return true
        }
        guard let open = openLibraryWindow else { return false }
        open()
        return true
    }
}

/// Records the window that hosts the view it is placed behind.
private struct LibraryWindowTracker: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView { TrackerView() }

    func updateNSView(_: NSView, context _: Context) {}

    private final class TrackerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { StillwaterAppDelegate.libraryWindow = window }
        }
    }
}

/// Hands the scene's `openWindow` action to the app delegate and records the library window.
private struct LibraryWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .background(LibraryWindowTracker())
            .onAppear { StillwaterAppDelegate.openLibraryWindow = { openWindow(id: "library") } }
    }
}

@main
struct StillwaterApp: App {
    @NSApplicationDelegateAdaptor(StillwaterAppDelegate.self) private var appDelegate
    @StateObject private var library = WallpaperLibrary()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        // Without an app bundle there is no icon file for the Dock to read, so set it from the bundled image.
        if let icon = NSImage.stillwaterIcon {
            NSApplication.shared.applicationIconImage = icon
        }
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
