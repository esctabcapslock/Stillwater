import SwiftUI

/// Asks what to do with library entries whose files have moved or been deleted. Nothing is removed unless it is
/// checked, so closing the sheet with the defaults keeps everything.
struct MissingWallpapersSheet: View {
    @ObservedObject var library: WallpaperLibrary
    @State private var removing = Set<UUID>()

    private var items: [Wallpaper] { library.missingWallpapers }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Some wallpapers could not be found", systemImage: "exclamationmark.triangle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Their files were moved or deleted. Check the ones to remove from the library; the others are kept.")
                .foregroundStyle(.secondary)
            List {
                ForEach(items) { wallpaper in
                    Toggle(isOn: binding(for: wallpaper.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wallpaper.title)
                            Text(wallpaper.kind.isSpine ? "Spine" : "Video")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(minHeight: 160)
            HStack {
                Button(removing.count == items.count ? "Keep All" : "Remove All") {
                    removing = removing.count == items.count ? [] : Set(items.map(\.id))
                }
                Spacer()
                Button(removing.isEmpty ? "Keep All" : "Remove \(removing.count) and Keep the Rest") {
                    library.resolveMissingWallpapers(removing: removing)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { removing.contains(id) },
            set: { isOn in
                if isOn { removing.insert(id) } else { removing.remove(id) }
            }
        )
    }
}
