import Foundation

extension LobbyInteractionProfile {
    /// The frontmost body-touch collider under the pointer, by UI depth.
    func bodyTouchHit(pointerInSkeletonLocal point: CGPoint) -> BodyTouch? {
        let destination = hitPriorityRigs.first?.skeletonRootTransformPath ?? []
        return bodyTouches
            .filter { touch in
                let corners = touch.colliderCornersInSkeletonLocal(using: destination)
                return corners.count == 4 && Self.polygonContains(corners, point)
            }
            .max { $0.uiWidget.depth < $1.uiWidget.depth }
    }

    /// Talk lines in order (`Talk_01_*`, `Talk_02_*`, ...). Each line starts from its lead clip,
    /// which plays the synced body clip alongside the mouth clip.
    var talkLines: [(lead: LobbyClip, clipNames: [String])] {
        var groups: [Int: [LobbyClip]] = [:]
        for clip in clips.values {
            let parts = clip.clipName.split(separator: "_")
            guard parts.count == 3, parts[0] == "Talk", let number = Int(parts[1]) else { continue }
            groups[number, default: []].append(clip)
        }
        return groups.keys.sorted().compactMap { number in
            guard let group = groups[number] else { return nil }
            let lead = group.first { !$0.syncPlayClipObjects.isEmpty } ?? group[0]
            return (lead, group.map(\.clipName))
        }
    }

    /// Tracks used by a talk line (mouth and body). They are emptied when the line ends so no pose lingers.
    func talkTracks(of lead: LobbyClip) -> Set<Int> {
        guard let line = talkLines.first(where: { $0.lead.clipName == lead.clipName }) else { return [lead.track] }
        return Set(clips.values.filter { line.clipNames.contains($0.clipName) }.map(\.track))
    }

    private static func polygonContains(_ polygon: [CGPoint], _ point: CGPoint) -> Bool {
        var inside = false
        var previous = polygon.count - 1
        for index in polygon.indices {
            let current = polygon[index]
            let last = polygon[previous]
            let straddles = (current.y > point.y) != (last.y > point.y)
            if straddles {
                let crossingX = (last.x - current.x) * (point.y - current.y) / (last.y - current.y) + current.x
                if point.x < crossingX { inside.toggle() }
            }
            previous = index
        }
        return inside
    }
}

/// Plays the character's talk lines when the body is touched: one line per touch, in order and wrapping around.
/// While a line is playing, every other touch is ignored (no next line, no petting, no eye tracking).
@MainActor
final class LobbyTalkSequencer {
    private var nextIndex = 0
    private var lockedUntil = Date.distantPast
    private var wasPressed = false
    private var pressStartedOnBody = false
    private var hoveredBody: LobbyInteractionProfile.BodyTouch?

    var isLocked: Bool { Date() < lockedUntil }

    struct Input {
        let profile: LobbyInteractionProfile
        let pointer: CGPoint
        let isPressed: Bool
        let hitRig: LobbyInteractionProfile.DragRig?
        let hasRigInProgress: Bool
    }

    /// Returns the rig that may start a drag this frame (nil while body touch or a talk line owns the pointer).
    /// - Parameters:
    ///   - play: starts a clip.
    ///   - duration: length in seconds of an animation by name.
    func resolve(
        _ input: Input,
        play: (LobbyInteractionProfile.LobbyClip) -> Void,
        duration: (String) -> Double
    ) -> LobbyInteractionProfile.DragRig? {
        let (profile, pointer, isPressed) = (input.profile, input.pointer, input.isPressed)
        let (hitRig, hasRigInProgress) = (input.hitRig, input.hasRigInProgress)
        let pressedNow = isPressed && !wasPressed
        wasPressed = isPressed
        if !isPressed { pressStartedOnBody = false }
        let body = profile.bodyTouchHit(pointerInSkeletonLocal: pointer)
        let bodyWins = body.map { touch in
            hitRig?.uiWidget.map { touch.uiWidget.depth > $0.depth } ?? true
        } ?? false
        if pressedNow, bodyWins, !hasRigInProgress {
            pressStartedOnBody = true
            if !isLocked { startNextLine(profile: profile, play: play, duration: duration) }
        }
        hoveredBody = bodyWins ? body : nil
        return isLocked || pressStartedOnBody || bodyWins ? nil : hitRig
    }

    struct ProbeState {
        let hit: Bool
        let label: String
        let overlays: [SpineColliderDebugShape]
    }

    /// Debug probe values with the body touch reported as the target when it owns the pointer.
    func debugState(
        hit: Bool,
        label: String,
        state: String,
        overlays: [SpineColliderDebugShape]
    ) -> ProbeState {
        guard let body = hoveredBody else { return ProbeState(hit: hit, label: label, overlays: overlays) }
        let marked = overlays.map { shape in
            shape.name == body.gameObject
                ? SpineColliderDebugShape(name: shape.name, points: shape.points, isHit: true, depth: shape.depth)
                : shape
        }
        let talking = isLocked ? " · talking" : ""
        return ProbeState(hit: true, label: "\(state) · \(body.gameObject)\(talking)", overlays: marked)
    }

    /// Call when the pointer leaves so the next press counts as a new touch.
    func pointerLost() {
        hoveredBody = nil
        wasPressed = false
        pressStartedOnBody = false
    }

    private func startNextLine(
        profile: LobbyInteractionProfile,
        play: (LobbyInteractionProfile.LobbyClip) -> Void,
        duration: (String) -> Double
    ) {
        let lines = profile.talkLines
        guard !lines.isEmpty else { return }
        let line = lines[nextIndex % lines.count]
        nextIndex = (nextIndex + 1) % lines.count
        play(line.lead)
        lockedUntil = Date().addingTimeInterval(line.clipNames.map(duration).max() ?? 0)
    }
}
