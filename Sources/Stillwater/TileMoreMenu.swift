import SwiftUI

/// The hover-revealed "more" button on a library card.
struct TileMoreMenu: View {
    let isActive: Bool
    let apply: () -> Void
    let requestRemoval: () -> Void

    var body: some View {
        Menu {
            Button("Apply", action: apply).disabled(isActive)
            Divider()
            Button("Remove from Library\u{2026}", role: .destructive, action: requestRemoval)
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Color.black.opacity(0.45))
                .font(.system(size: 20))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(8)
        .help("More actions")
    }
}
