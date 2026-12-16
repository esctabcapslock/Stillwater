import Foundation

/// How a video is sized on the desktop.
enum VideoFit: String, Codable, CaseIterable, Identifiable {
    case fill
    case fit
    case fitWidth
    case fitHeight
    case stretch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fill: "Fill Screen"
        case .fit: "Fit Inside"
        case .fitWidth: "Fit Width"
        case .fitHeight: "Fit Height"
        case .stretch: "Stretch"
        }
    }

    var detail: String {
        switch self {
        case .fill: "Covers the screen and crops the overflow."
        case .fit: "Shows the whole video with bars if needed."
        case .fitWidth: "Matches the screen width; the top and bottom may be cropped or empty."
        case .fitHeight: "Matches the screen height; the sides may be cropped or empty."
        case .stretch: "Stretches to the screen and distorts the picture."
        }
    }
}
