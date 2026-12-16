import Foundation

// MARK: - Interactions

enum InteractionTrigger: String, Codable {
    case enter, leave, press, release, drag
}

struct InteractionEvent: Equatable {
    var type: InteractionTrigger
    var action: InteractionAction
}

extension InteractionEvent: Codable {
    private enum CodingKeys: String, CodingKey { case type }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .type)
        guard let trigger = InteractionTrigger(rawValue: name) else {
            throw DecodingError.dataCorruptedError(
                forKey: .type, in: container, debugDescription: "Unknown trigger \"\(name)\"."
            )
        }
        type = trigger
        action = try InteractionAction(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try action.encode(to: encoder)
    }
}

struct InteractionArea: Equatable, Codable {
    var polygon: [InteractionPoint]
    var depth = 0

    private enum CodingKeys: String, CodingKey { case polygon, depth }

    init(polygon: [InteractionPoint], depth: Int = 0) {
        self.polygon = polygon
        self.depth = depth
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        polygon = try container.decode([InteractionPoint].self, forKey: .polygon)
        depth = try container.decodeIfPresent(Int.self, forKey: .depth) ?? 0
        guard polygon.count >= 3 else {
            throw DecodingError.dataCorruptedError(
                forKey: .polygon, in: container, debugDescription: "A polygon needs at least three points."
            )
        }
    }

    func contains(_ point: CGPoint) -> Bool {
        var inside = false
        var previous = polygon.count - 1
        for index in polygon.indices {
            let current = polygon[index]
            let last = polygon[previous]
            if (current.y > Double(point.y)) != (last.y > Double(point.y)) {
                let crossing = (last.x - current.x) * (Double(point.y) - current.y) / (last.y - current.y) + current.x
                if Double(point.x) < crossing { inside.toggle() }
            }
            previous = index
        }
        return inside
    }
}

struct Interaction: Equatable {
    var id: String
    var enabled = true
    var area: InteractionArea?
    /// Seconds the button must be held before the press, drag and release events apply.
    var holdDelay = 0.0
    var events: [InteractionEvent] = []
}

extension Interaction: Codable {
    private enum CodingKeys: String, CodingKey { case id, enabled, area, holdDelay, events }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        area = try container.decodeIfPresent(InteractionArea.self, forKey: .area)
        holdDelay = try max(0, container.decodeIfPresent(Double.self, forKey: .holdDelay) ?? 0)
        events = try container.lenientArray(InteractionEvent.self, forKey: .events)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if !enabled { try container.encode(false, forKey: .enabled) }
        try container.encodeIfPresent(area, forKey: .area)
        if holdDelay > 0 { try container.encode(holdDelay, forKey: .holdDelay) }
        try container.encode(events, forKey: .events)
    }
}

// MARK: - The file

struct StillwaterInteraction: Equatable {
    static let format = "stillwater-bone-interaction"
    static let currentVersion = 1
    static let fileExtension = "stillwater.json"

    var scene: InteractionScene?
    var defaultMix = 0.2
    /// The animation shown when the library has no selection.
    var defaultAnimation: String?
    /// The bone the gaze follows when no interaction names one.
    var targetBone: String?
    /// The kinds of sound the file uses, each with its own switch and volume in the settings.
    var audioTypes: [AudioTypeDefinition] = []
    var start: [InteractionAction] = []
    var interactions: [Interaction] = []
    /// Problems found while reading; not part of the file.
    var warnings: [String] = []
    /// The folder of the file this was read from, which sound paths are relative to. Not part of the file.
    var baseURL: URL?
}

extension StillwaterInteraction: Codable {
    private enum CodingKeys: String, CodingKey {
        case format, version, scene, defaultMix, defaultAnimation, targetBone, audioTypes, start, interactions
    }

    enum Failure: LocalizedError {
        case notAnInteractionFile
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .notAnInteractionFile: "This is not a Stillwater interaction file."
            case let .unsupportedVersion(version): "Interaction file version \(version) is not supported."
            }
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decodeIfPresent(String.self, forKey: .format) == Self.format else {
            throw Failure.notAnInteractionFile
        }
        let version = try container.decode(Int.self, forKey: .version)
        guard version == Self.currentVersion else { throw Failure.unsupportedVersion(version) }
        scene = try container.decodeIfPresent(InteractionScene.self, forKey: .scene)
        defaultMix = try container.decodeIfPresent(Double.self, forKey: .defaultMix) ?? 0.2
        defaultAnimation = try container.decodeIfPresent(String.self, forKey: .defaultAnimation)
        targetBone = try container.decodeIfPresent(String.self, forKey: .targetBone)
        audioTypes = try container.lenientArray(AudioTypeDefinition.self, forKey: .audioTypes)
        start = try container.lenientArray(InteractionAction.self, forKey: .start)
        interactions = try container.lenientArray(Interaction.self, forKey: .interactions)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.format, forKey: .format)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encodeIfPresent(scene, forKey: .scene)
        try container.encode(defaultMix, forKey: .defaultMix)
        try container.encodeIfPresent(defaultAnimation, forKey: .defaultAnimation)
        try container.encodeIfPresent(targetBone, forKey: .targetBone)
        if !audioTypes.isEmpty { try container.encode(audioTypes, forKey: .audioTypes) }
        if !start.isEmpty { try container.encode(start, forKey: .start) }
        try container.encode(interactions, forKey: .interactions)
    }
}
