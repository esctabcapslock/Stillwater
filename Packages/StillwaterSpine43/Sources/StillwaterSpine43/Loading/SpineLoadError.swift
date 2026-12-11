import Foundation

public enum SpineLoadError: LocalizedError {
    case fileUnreadable(URL)
    case atlasInvalid(String)
    case skeletonInvalid(String)
    case noMetalDevice

    public var errorDescription: String? {
        switch self {
        case let .fileUnreadable(url): "Could not read \(url.lastPathComponent)."
        case let .atlasInvalid(message): "The atlas could not be parsed: \(message)"
        case let .skeletonInvalid(message): "The skeleton could not be parsed: \(message)"
        case .noMetalDevice: "No Metal device is available."
        }
    }
}
