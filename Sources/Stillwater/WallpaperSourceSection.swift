import AppKit
import SwiftUI

/// One file a wallpaper plays. `url` is nil when the saved reference can no longer be resolved.
struct WallpaperSourceFile: Identifiable {
    let label: String
    let url: URL?

    var id: String { label }
    var exists: Bool { url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// The file itself when it exists, otherwise the nearest folder that does, so the button still helps.
    var revealTarget: URL? {
        guard let url else { return nil }
        var candidate = url
        while !FileManager.default.fileExists(atPath: candidate.path) {
            let parent = candidate.deletingLastPathComponent()
            guard parent.path != candidate.path else { return nil }
            candidate = parent
        }
        return candidate
    }

    func reveal() {
        guard let target = revealTarget else { return }
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }
}

/// Shows where the original files are and opens their folder in Finder.
struct WallpaperSourceSection: View {
    let files: [WallpaperSourceFile]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Source Files").font(.subheadline.weight(.semibold))
            ForEach(files) { file in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(file.label).font(.caption).foregroundStyle(.secondary)
                        if !file.exists {
                            Label("Not found", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        Button {
                            file.reveal()
                        } label: {
                            Label("Show in Finder", systemImage: "folder")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .disabled(file.revealTarget == nil)
                        .help(file.exists ? "Show in Finder" : "Open the nearest folder that still exists")
                    }
                    Text(file.url.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "Unknown location")
                        .font(.caption.monospaced())
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(file.url?.path ?? "")
                }
            }
        }
    }
}
