import Foundation

enum LibraryFilter: Hashable {
    case all
    case onDesktop
    case spine
    case video

    var title: String {
        switch self {
        case .all: "All Wallpapers"
        case .onDesktop: "On Desktop"
        case .spine: "Spine"
        case .video: "Videos"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .onDesktop: "menubar.dock.rectangle"
        case .spine: "figure.arms.open"
        case .video: "film"
        }
    }

    func includes(_ wallpaper: Wallpaper, activeID: UUID?) -> Bool {
        switch self {
        case .all: true
        case .onDesktop: wallpaper.id == activeID
        case .spine: wallpaper.kind.isSpine
        case .video: wallpaper.kind == .video
        }
    }
}
