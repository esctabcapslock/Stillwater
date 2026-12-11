import AppKit

/// What the debug overlay shows for one frame.
struct InteractionProbe {
    var hit = false
    var label = ""
    var overlays: [SpineColliderDebugShape] = []
    var targetPoint: CGPoint?
    var targetDetail = ""
}

/// Plays an interaction file: finds the area under the pointer, runs the events of the area that owns a press,
/// and keeps the bones that follow the pointer. It holds no view, so it can live as long as the scene handlers.
@MainActor
final class InteractionRunner {
    /// Called for every `sound` action; playback is not implemented yet.
    var playSound: (SoundAction) -> Void = { _ in }

    let model: StillwaterInteraction
    private let hittable: [Interaction]
    private let outroMix: [String: Double]

    private var pointer: CGPoint?
    private var pressed = false
    private var releasePending = false
    /// A press that began while a locked action played does not start anything, even after the lock ends.
    private var pressBlocked = false
    /// Seconds of animation time until a locking action has finished. It counts down with the frames, so it
    /// stands still while the wallpaper is paused.
    private var lockRemaining = 0.0
    private var hold: Hold?
    private var hoveredID: String?
    private var cyclePositions: [String: Int] = [:]
    private var returning: [String: FollowAction] = [:]

    /// The interaction that owns the current press.
    private struct Hold {
        let interaction: Interaction
        let acquiredAt: Date
        let dragStart: CGPoint?
        var active = false
        var follows: [FollowAction] = []
    }

    init(model: StillwaterInteraction) {
        self.model = model
        // The frontmost area wins; areas of equal depth keep their order in the file.
        hittable = model.interactions.enumerated()
            .filter { $0.element.enabled && $0.element.area != nil }
            .sorted { ($1.element.area?.depth ?? 0, $0.offset) < ($0.element.area?.depth ?? 0, $1.offset) }
            .map(\.element)
        var mixes: [String: Double] = [:]
        let allActions = model.start + model.interactions.flatMap { $0.events.map(\.action) }
        for play in allActions.flatMap(Self.plays) {
            if let mix = play.outroMix { mixes[play.clip] = mix }
        }
        outroMix = mixes
    }

    private static func plays(in action: InteractionAction) -> [PlayAction] {
        switch action.kind {
        case let .play(play): play.allPlays
        case let .cycle(cycle): cycle.items.flatMap(\.actions).flatMap(plays)
        default: []
        }
    }

    // MARK: - Input

    /// `point` is in skeleton coordinates, nil when the pointer is outside.
    func setPointer(_ point: CGPoint?, pressed isPressed: Bool) {
        let wasPressed = pressed
        pressed = isPressed
        pointer = point
        if wasPressed, !isPressed {
            releasePending = true
            if hold?.active == false { hold = nil }
        }
        if point == nil, hold?.active == false { hold = nil }
        if !isPressed { pressBlocked = false }
    }

    private var isLocked: Bool { lockRemaining > 0 }

    private func frontmost(at point: CGPoint) -> Interaction? {
        hittable.first { $0.area?.contains(point) == true }
    }

    private static func followBone(of interaction: Interaction) -> String? {
        interaction.events.lazy.compactMap { event -> String? in
            if case let .follow(follow) = event.action.kind { follow.bone } else { nil }
        }.first
    }

    // MARK: - Frame steps

    /// Decides what the pointer starts or ends. Runs once per frame after the pose is settled.
    /// `debug` is true only while the debug overlay is shown; then the label and outlines are prepared.
    func settle(scene: any SpineRigScene, showsTarget: Bool, debug: Bool) -> InteractionProbe {
        let now = Date()
        let candidate = pointer.flatMap(frontmost(at:))
        // While a locked action plays only areas without a followed bone stay reachable, so hovering still shows them.
        let reachable = candidate.flatMap { isLocked && Self.followBone(of: $0) != nil ? nil : $0 }
        updateHover(to: reachable, scene: scene)
        if pointer != nil {
            if pressed, !wasPressedBefore, isLocked { pressBlocked = true }
            if pressed, hold == nil, !pressBlocked, !isLocked, let candidate {
                hold = Hold(interaction: candidate, acquiredAt: now, dragStart: pointer)
            }
        }
        wasPressedBefore = pressed
        if let current = hold, !current.active, pressed, held(current, at: now) {
            activate(scene: scene)
        }
        if releasePending {
            finishPress(scene: scene)
            releasePending = false
        }
        return probe(scene: scene, reachable: reachable, showsTarget: showsTarget, debug: debug)
    }

    private var wasPressedBefore = false

    private func held(_ hold: Hold, at now: Date) -> Bool {
        now.timeIntervalSince(hold.acquiredAt) >= hold.interaction.holdDelay
    }

    private func viewPoint(_ point: CGPoint, _ scene: any SpineRigScene) -> CGPoint {
        SpineHeadHitTesting.viewPoint(fromSkeletonPoint: point, controller: scene)
    }

    private func updateHover(to next: Interaction?, scene: any SpineRigScene) {
        guard next?.id != hoveredID else { return }
        if let old = hittable.first(where: { $0.id == hoveredID }) { run(.leave, of: old, scene: scene) }
        hoveredID = next?.id
        if let next { run(.enter, of: next, scene: scene) }
    }

    private func activate(scene: any SpineRigScene) {
        guard var current = hold else { return }
        // A bone still easing back from an earlier drag snaps home so the new drag starts from rest.
        for follow in returning.values {
            scene.bone(named: follow.bone)?.localPosition = restPosition(of: follow)
        }
        returning.removeAll()
        current.active = true
        let interaction = current.interaction
        for (index, event) in interaction.events.enumerated() where event.type == .press {
            run(event.action, key: "\(interaction.id)#\(index)", scene: scene)
        }
        for (index, event) in interaction.events.enumerated() where event.type == .drag {
            if case let .follow(follow) = event.action.kind {
                current.follows.append(follow)
            } else {
                run(event.action, key: "\(interaction.id)#\(index)", scene: scene)
            }
        }
        hold = current
    }

    private func finishPress(scene: any SpineRigScene) {
        if let current = hold, current.active {
            let interaction = current.interaction
            for (index, event) in interaction.events.enumerated() where event.type == .release {
                run(event.action, key: "\(interaction.id)#\(index)", scene: scene)
            }
            for follow in current.follows { returning[follow.bone] = follow }
        }
        hold = nil
    }

    /// Moves the dragged and the returning bones. Runs once per frame after the animation is applied.
    func pose(scene: any SpineRigScene, delta: Double) {
        lockRemaining = max(0, lockRemaining - delta)
        if let current = hold, current.active {
            for follow in current.follows {
                guard let bone = scene.bone(named: follow.bone) else { continue }
                let target = pressed
                    ? followTarget(follow, dragStart: current.dragStart, bone: bone)
                    : restPosition(of: follow)
                let speed = pressed ? follow.speed : follow.returnSpeed ?? follow.speed
                bone.localPosition = Self.approach(bone.localPosition, target, speed: speed, delta: delta)
            }
        }
        for (name, follow) in returning {
            guard let bone = scene.bone(named: name) else {
                returning.removeValue(forKey: name)
                continue
            }
            let target = restPosition(of: follow)
            let speed = follow.returnSpeed ?? follow.speed
            let next = Self.approach(bone.localPosition, target, speed: speed, delta: delta)
            bone.localPosition = next
            if hypot(next.x - target.x, next.y - target.y) < 0.01 { returning.removeValue(forKey: name) }
        }
    }

    private static func approach(_ current: CGPoint, _ target: CGPoint, speed: Double, delta: Double) -> CGPoint {
        let fraction = min(1, max(0, speed * delta * 60))
        return CGPoint(
            x: current.x + (target.x - current.x) * fraction,
            y: current.y + (target.y - current.y) * fraction
        )
    }

    // MARK: - Following

    private func restPosition(of follow: FollowAction) -> CGPoint {
        CGPoint(x: follow.origin.x * 100, y: follow.origin.y * 100)
    }

    /// Where a followed bone heads, in its parent's local space; positions in the file are in units of 100.
    private func followTarget(_ follow: FollowAction, dragStart: CGPoint?, bone: any SpineBoneHandle) -> CGPoint {
        guard let pointer else { return restPosition(of: follow) }
        let toParent = bone.parentLocalConverter()
        let pointerLocal = toParent?(pointer) ?? pointer
        func clamp(_ value: Double, _ low: Double?, _ high: Double?) -> Double {
            min(high ?? .infinity, max(low ?? -.infinity, value))
        }
        if follow.mode == .absolute {
            return CGPoint(
                x: clamp(pointerLocal.x / 100, follow.min?.x, follow.max?.x) * 100,
                y: clamp(pointerLocal.y / 100, follow.min?.y, follow.max?.y) * 100
            )
        }
        let originLocal = dragStart.map { toParent?($0) ?? $0 } ?? pointerLocal
        let deltaX = (pointerLocal.x - originLocal.x) / 100
        let deltaY = (pointerLocal.y - originLocal.y) / 100
        return CGPoint(
            x: clamp(follow.origin.x + deltaX + follow.centerOffset.x, follow.min?.x, follow.max?.x) * 100,
            y: clamp(follow.origin.y + deltaY + follow.centerOffset.y, follow.min?.y, follow.max?.y) * 100
        )
    }

    // MARK: - Actions

    private func run(_ trigger: InteractionTrigger, of interaction: Interaction, scene: any SpineRigScene) {
        for (index, event) in interaction.events.enumerated() where event.type == trigger {
            run(event.action, key: "\(interaction.id)#\(index)", scene: scene)
        }
    }

    /// Runs the start actions. Animations are left out when the library selected another animation than the one
    /// the start actions begin with, but sounds such as the music always start.
    func runStart(scene: any SpineRigScene, includingAnimations: Bool) {
        for (index, action) in model.start.enumerated() {
            if case .play = action.kind, !includingAnimations { continue }
            run(action, key: "start#\(index)", scene: scene)
        }
    }

    /// True when the start actions can play on this skeleton and begin with `animation`.
    func canRunStart(for animation: String, scene: any SpineRigScene) -> Bool {
        guard case let .play(first)? = model.start.first?.kind, first.clip == animation else { return false }
        return model.start.flatMap(Self.plays).allSatisfy { scene.animation(named: $0.clip) != nil }
    }

    private func run(_ action: InteractionAction, key cycleKey: String, scene: any SpineRigScene) {
        switch action.kind {
        case let .play(play):
            self.play(play, scene: scene)
            if action.lock { lock(for: [play], scene: scene) }
        case let .sound(sound):
            playSound(sound)
        case .follow:
            break
        case let .cycle(cycle):
            guard !cycle.items.isEmpty else { return }
            let key = cycle.group ?? cycleKey
            let position = cyclePositions[key, default: 0] % cycle.items.count
            cyclePositions[key] = (position + 1) % cycle.items.count
            let item = cycle.items[position].actions
            for (index, inner) in item.enumerated() { run(inner, key: "\(cycleKey)/\(index)", scene: scene) }
            if action.lock { lock(for: item.flatMap(Self.plays), scene: scene) }
        }
    }

    private func lock(for plays: [PlayAction], scene: any SpineRigScene) {
        let seconds = plays.flatMap { [$0] + $0.alongside }
            .map { scene.animation(named: $0.clip)?.duration ?? 0 }
            .max() ?? 0
        lockRemaining = seconds
    }

    private func play(_ action: PlayAction, scene: any SpineRigScene) {
        guard scene.animation(named: action.clip) != nil else { return }
        let outgoing = scene.current(track: action.track)?.animationName
        let entry = scene.play(action.clip, track: action.track, loop: action.loop)
        if let mix = explicitMix(action.mix) ?? outgoing.flatMap({ explicitMix(outroMix[$0]) }) {
            entry?.mixDuration = Float(mix)
        }
        if action.releaseAfter, action.queue.isEmpty {
            scene.enqueueRelease(track: action.track, mixDuration: Float(model.defaultMix))
        }
        for other in action.alongside { play(other, scene: scene) }
        for next in action.queue where scene.animation(named: next.clip) != nil {
            let queued = scene.enqueue(next.clip, track: next.track, loop: next.loop)
            if let mix = explicitMix(next.mix) ?? explicitMix(action.outroMix) { queued?.mixDuration = Float(mix) }
            if next.releaseAfter, next.queue.isEmpty {
                scene.enqueueRelease(track: next.track, mixDuration: Float(model.defaultMix))
            }
        }
    }

    /// A mix of 0 is treated as unset so poses blend instead of snapping.
    private func explicitMix(_ value: Double?) -> Double? {
        value.flatMap { $0 > 0 ? $0 : nil }
    }

    // MARK: - Debug probe

    private func probe(
        scene: any SpineRigScene,
        reachable: Interaction?,
        showsTarget: Bool,
        debug: Bool
    ) -> InteractionProbe {
        let current = hold?.interaction ?? reachable
        var result = InteractionProbe()
        result.hit = current != nil
        // Without the debug overlay nothing reads the label or outlines, so they are not built every frame.
        guard debug else { return result }
        let state = pressed ? "Selected" : "Hover"
        let bone = current.flatMap(Self.followBone(of:))
        if let current, bone == nil {
            result.label = "\(state) · \(current.id)" + (isLocked ? " · talking" : "")
        } else {
            let name = current.map { "\($0.id) · \(bone ?? "")" } ?? "none"
            result.label = "\(state) · \(name)" + Self.motionSummary(scene)
        }
        let targetBone = bone ?? (showsTarget ? model.targetBone : nil)
        if let targetBone, let handle = scene.bone(named: targetBone) {
            result.targetPoint = viewPoint(handle.worldPosition, scene)
        }
        result.targetDetail = bone.map { "\($0) · following" } ?? targetBone.map { "\($0) · profile target" } ?? ""
        result.overlays = hittable.compactMap { interaction in
            guard let area = interaction.area else { return nil }
            return SpineColliderDebugShape(
                name: interaction.id,
                points: area.polygon.map { viewPoint($0.cgPoint, scene) },
                isHit: interaction.id == current?.id,
                depth: area.depth
            )
        }
        return result
    }

    /// Every track on every frame, e.g. " · T0 Idle_01 · T1 - · T2 Pat_01_A", so empty tracks show too.
    static func motionSummary(_ scene: any SpineRigScene) -> String {
        let names = (0 ..< 5).map { track in
            "T\(track) " + (scene.current(track: track)?.animationName ?? "-")
        }
        return " · " + names.joined(separator: " · ")
    }
}
