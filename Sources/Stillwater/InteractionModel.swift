import Foundation

// swiftlint:disable identifier_name

/// Collects the problems found while reading an interaction file. Reading continues past them: the unusable
/// interaction or event is skipped, so a file written for a newer version still loads.
final class InteractionWarnings {
    private(set) var messages: [String] = []

    func add(_ message: String) { messages.append(message) }
}

extension CodingUserInfoKey {
    static let interactionWarnings = CodingUserInfoKey(rawValue: "stillwater.interaction.warnings")!
}

private extension Decoder {
    func warn(_ message: String) {
        (userInfo[.interactionWarnings] as? InteractionWarnings)?.add(message)
    }
}

/// Decodes an element that may be unusable: a failure is reported as a warning and leaves `value` nil, so the
/// surrounding array keeps its other elements.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        do {
            value = try Value(from: decoder)
        } catch {
            decoder.warn("Skipped an unusable entry: \(Self.describe(error))")
            value = nil
        }
    }

    private static func describe(_ error: Error) -> String {
        if case let DecodingError.dataCorrupted(context) = error { return context.debugDescription }
        if case let DecodingError.keyNotFound(key, _) = error { return "missing \"\(key.stringValue)\"" }
        if case let DecodingError.typeMismatch(_, context) = error { return context.debugDescription }
        return error.localizedDescription
    }
}

extension KeyedDecodingContainer {
    func lenientArray<Element: Decodable>(_: Element.Type, forKey key: Key) throws -> [Element] {
        guard contains(key) else { return [] }
        return try decode([Lenient<Element>].self, forKey: key).compactMap(\.value)
    }
}

/// A point or a pair of numbers, written as `[x, y]`.
struct InteractionPoint: Equatable, Codable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        x = try container.decode(Double.self)
        y = try container.decode(Double.self)
        guard container.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A point has two numbers.")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(x)
        try container.encode(y)
    }

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

// MARK: - Scene

struct InteractionScene: Equatable, Codable {
    struct Camera: Equatable, Codable {
        var centerX: Double
        var centerY: Double
        var height: Double
    }

    struct AspectScale: Equatable, Codable {
        var wide: Double
        var narrow: Double

        /// Interpolates around the standard display aspect ratio; 1 means no change.
        func scale(for aspect: CGFloat) -> CGFloat {
            let standard = 2.0555556
            let narrowAspect = 1.3333334
            let wideAspect = 2.1666667
            let amount: Double
            let range: Double
            if aspect >= standard {
                amount = min(1, max(0, (Double(aspect) - standard) / (wideAspect - standard)))
                range = wide - 1
            } else {
                amount = min(1, max(0, (standard - Double(aspect)) / (standard - narrowAspect)))
                range = narrow - 1
            }
            return CGFloat(1 + amount * range)
        }
    }

    var camera: Camera?
    var aspectScale: AspectScale?
    var background: String?
}

// MARK: - Actions

/// Plays an animation, optionally with others at the same time and one after it.
struct PlayAction: Equatable {
    var clip: String
    var track = 0
    var loop = false
    /// Crossfade seconds into this animation; nil uses the file's default.
    var mix: Double?
    /// Crossfade seconds used when another animation replaces this one.
    var outroMix: Double?
    var alongside: [PlayAction] = []
    /// At most one action started after this one finishes.
    var queue: [PlayAction] = []
    var releaseAfter = false
}

/// A play action written inside another one, which names its kind like any other action.
private struct NestedPlay: Encodable {
    let play: PlayAction

    private enum Key: String, CodingKey { case `do` }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode("play", forKey: .do)
        try play.encode(to: encoder)
    }
}

extension PlayAction: Codable {
    private enum CodingKeys: String, CodingKey {
        case clip, track, loop, mix, outroMix, alongside, queue, releaseAfter
    }

    private enum Alongside: Decodable {
        case name(String)
        case full(PlayAction)

        init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self = .name(name)
            } else {
                self = try .full(PlayAction(from: decoder))
            }
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        clip = try container.decode(String.self, forKey: .clip)
        track = try container.decodeIfPresent(Int.self, forKey: .track) ?? 0
        loop = try container.decodeIfPresent(Bool.self, forKey: .loop) ?? false
        mix = try container.decodeIfPresent(Double.self, forKey: .mix)
        outroMix = try container.decodeIfPresent(Double.self, forKey: .outroMix)
        releaseAfter = try container.decodeIfPresent(Bool.self, forKey: .releaseAfter) ?? false
        let named = try container.lenientArray(Alongside.self, forKey: .alongside)
        alongside = named.map { item in
            switch item {
            case let .full(action): action
            case let .name(name): PlayAction(clip: name, track: track, loop: loop, mix: mix)
            }
        }
        queue = try container.decodeIfPresent(PlayAction.self, forKey: .queue).map { [$0] } ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(clip, forKey: .clip)
        if track != 0 { try container.encode(track, forKey: .track) }
        try container.encodeIfPresent(loop, forKey: .loop)
        try container.encodeIfPresent(mix, forKey: .mix)
        try container.encodeIfPresent(outroMix, forKey: .outroMix)
        if releaseAfter { try container.encode(true, forKey: .releaseAfter) }
        if !alongside.isEmpty { try container.encode(alongside.map(NestedPlay.init), forKey: .alongside) }
        try container.encodeIfPresent(queue.first.map(NestedPlay.init), forKey: .queue)
    }

    /// Every animation name this action refers to, including the ones it starts and queues.
    var allPlays: [PlayAction] { [self] + alongside.flatMap(\.allPlays) + queue.flatMap(\.allPlays) }
}

/// A kind of sound that the file defines, with its own switch and volume in the settings.
struct AudioTypeDefinition: Equatable, Codable, Identifiable {
    /// Name that sounds refer to.
    var id: String
    /// Shown in the settings; the id when the file gives none.
    var title: String
    /// Volume the settings start with, 0 to 1.
    var volume = 1.0
    /// Whether the settings start with it switched on.
    var enabled = true

    private enum CodingKeys: String, CodingKey { case id, title, volume, enabled }

    init(id: String, title: String? = nil, volume: Double = 1, enabled: Bool = true) {
        self.id = id
        self.title = title ?? id
        self.volume = volume
        self.enabled = enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? id
        volume = try min(1, max(0, container.decodeIfPresent(Double.self, forKey: .volume) ?? 1))
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if title != id { try container.encode(title, forKey: .title) }
        if volume != 1 { try container.encode(volume, forKey: .volume) }
        if !enabled { try container.encode(false, forKey: .enabled) }
    }
}

/// How a sound repeats. Written as `true` for the defaults, or as an object. Times are in seconds of the file.
struct SoundLoop: Equatable, Codable {
    /// Where the sound jumps back to.
    var start = 0.0
    /// Where the repeated part ends; 0 is the end of the file.
    var end = 0.0
    /// Where the first play begins.
    var offset = 0.0
    /// Length of the cross-fade between the end of one round and the start of the next.
    var transition = 0.0

    private enum CodingKeys: String, CodingKey { case start, end, offset, transition }

    init(start: Double = 0, end: Double = 0, offset: Double = 0, transition: Double = 0) {
        self.start = start
        self.end = end
        self.offset = offset
        self.transition = transition
    }

    init(from decoder: Decoder) throws {
        if let flag = try? decoder.singleValueContainer().decode(Bool.self) {
            guard flag else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "off"))
            }
            self.init()
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func time(_ key: CodingKeys) throws -> Double {
            try max(0, container.decodeIfPresent(Double.self, forKey: key) ?? 0)
        }
        try self.init(start: time(.start), end: time(.end), offset: time(.offset), transition: time(.transition))
    }

    func encode(to encoder: Encoder) throws {
        if self == SoundLoop() {
            var container = encoder.singleValueContainer()
            try container.encode(true)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        if start > 0 { try container.encode(start, forKey: .start) }
        if end > 0 { try container.encode(end, forKey: .end) }
        if offset > 0 { try container.encode(offset, forKey: .offset) }
        if transition > 0 { try container.encode(transition, forKey: .transition) }
    }
}

struct SoundAction: Equatable, Codable {
    var file: String
    /// The id of an audio type the file defines; nil plays at the sound's own volume with no switch.
    var audioType: String?
    var volume = 1.0
    /// Nil plays once.
    var loop: SoundLoop?
    /// Seconds after the action starts before the sound begins.
    var delay = 0.0

    private enum CodingKeys: String, CodingKey { case file, audioType, volume, loop, delay }

    init(file: String, audioType: String? = nil, volume: Double = 1, loop: SoundLoop? = nil, delay: Double = 0) {
        self.file = file
        self.audioType = audioType
        self.volume = volume
        self.loop = loop
        self.delay = delay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        file = try container.decode(String.self, forKey: .file)
        audioType = try container.decodeIfPresent(String.self, forKey: .audioType)
        volume = try min(1, max(0, container.decodeIfPresent(Double.self, forKey: .volume) ?? 1))
        // `false` and `null` both mean no repeat.
        loop = (try? container.decodeIfPresent(SoundLoop.self, forKey: .loop)) ?? nil
        delay = try max(0, container.decodeIfPresent(Double.self, forKey: .delay) ?? 0)
        guard Self.isSafe(file) else {
            throw DecodingError.dataCorruptedError(
                forKey: .file, in: container, debugDescription: "The sound path \"\(file)\" leaves the folder."
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(file, forKey: .file)
        try container.encodeIfPresent(audioType, forKey: .audioType)
        if volume != 1 { try container.encode(volume, forKey: .volume) }
        try container.encodeIfPresent(loop, forKey: .loop)
        if delay > 0 { try container.encode(delay, forKey: .delay) }
    }

    /// A relative path that stays inside the folder of the interaction file.
    static func isSafe(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.hasPrefix("~")
            && !path.split(separator: "/").contains("..")
    }
}

/// Moves a bone toward the pointer while it is dragged.
struct FollowAction: Equatable, Codable {
    enum Mode: String, Codable {
        /// The bone moves by how far the pointer travelled since the press.
        case relative
        /// The bone goes to the pointer.
        case absolute
    }

    var bone: String
    var mode = Mode.relative
    /// Limits of the bone's local position in units of 100; nil means no limit.
    var min: InteractionPoint?
    var max: InteractionPoint?
    var speed = 0.2
    var returnSpeed: Double?
    var origin = InteractionPoint(x: 0, y: 0)
    var centerOffset = InteractionPoint(x: 0, y: 0)

    private enum CodingKeys: String, CodingKey {
        case bone, mode, min, max, speed, returnSpeed, origin, centerOffset
    }

    init(bone: String) { self.bone = bone }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bone = try container.decode(String.self, forKey: .bone)
        mode = try container.decodeIfPresent(Mode.self, forKey: .mode) ?? .relative
        min = try container.decodeIfPresent(InteractionPoint.self, forKey: .min)
        max = try container.decodeIfPresent(InteractionPoint.self, forKey: .max)
        speed = try container.decodeIfPresent(Double.self, forKey: .speed) ?? 0.2
        returnSpeed = try container.decodeIfPresent(Double.self, forKey: .returnSpeed)
        origin = try container.decodeIfPresent(InteractionPoint.self, forKey: .origin) ?? origin
        centerOffset = try container.decodeIfPresent(InteractionPoint.self, forKey: .centerOffset) ?? centerOffset
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(bone, forKey: .bone)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(min, forKey: .min)
        try container.encodeIfPresent(max, forKey: .max)
        try container.encode(speed, forKey: .speed)
        try container.encodeIfPresent(returnSpeed, forKey: .returnSpeed)
        try container.encode(origin, forKey: .origin)
        try container.encode(centerOffset, forKey: .centerOffset)
    }
}

/// One action, or several that run together. Written as an action or as an array of actions.
struct ActionList: Equatable {
    var actions: [InteractionAction]

    init(_ actions: [InteractionAction]) { self.actions = actions }
}

extension ActionList: Codable {
    init(from decoder: Decoder) throws {
        if var list = try? decoder.unkeyedContainer() {
            var actions: [InteractionAction] = []
            while !list.isAtEnd {
                if let action = try list.decode(Lenient<InteractionAction>.self).value { actions.append(action) }
            }
            self.actions = actions
        } else {
            actions = try [InteractionAction(from: decoder)]
        }
    }

    func encode(to encoder: Encoder) throws {
        if actions.count == 1, let only = actions.first {
            try only.encode(to: encoder)
        } else {
            var container = encoder.unkeyedContainer()
            for action in actions { try container.encode(action) }
        }
    }
}

/// Runs the next item of a list on every call and wraps around.
struct CycleAction: Equatable {
    var items: [ActionList]
    /// Cycles with the same group share one position.
    var group: String?
}

extension CycleAction: Codable {
    private enum CodingKeys: String, CodingKey { case items, group }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.lenientArray(ActionList.self, forKey: .items)
        group = try container.decodeIfPresent(String.self, forKey: .group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(group, forKey: .group)
    }
}

/// One thing to do. `lock` blocks every other interaction until the action has finished.
struct InteractionAction: Equatable {
    enum Kind: Equatable {
        case play(PlayAction)
        case sound(SoundAction)
        case follow(FollowAction)
        case cycle(CycleAction)
    }

    var kind: Kind
    var lock = false
}

extension InteractionAction: Codable {
    private enum CodingKeys: String, CodingKey { case `do`, lock }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lock = try container.decodeIfPresent(Bool.self, forKey: .lock) ?? false
        let name = try container.decode(String.self, forKey: .do)
        switch name {
        case "play": kind = try .play(PlayAction(from: decoder))
        case "sound": kind = try .sound(SoundAction(from: decoder))
        case "follow": kind = try .follow(FollowAction(from: decoder))
        case "cycle": kind = try .cycle(CycleAction(from: decoder))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .do, in: container, debugDescription: "Unknown action \"\(name)\"."
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if lock { try container.encode(true, forKey: .lock) }
        switch kind {
        case let .play(action):
            try container.encode("play", forKey: .do)
            try action.encode(to: encoder)
        case let .sound(action):
            try container.encode("sound", forKey: .do)
            try action.encode(to: encoder)
        case let .follow(action):
            try container.encode("follow", forKey: .do)
            try action.encode(to: encoder)
        case let .cycle(action):
            try container.encode("cycle", forKey: .do)
            try action.encode(to: encoder)
        }
    }
}

// swiftlint:enable identifier_name
