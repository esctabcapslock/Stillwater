import AppKit

/// Everything loaded from disk for one character, shared by the views of every display.
@MainActor
struct SpineRuntimeAssets {
    let character: any SpineRigAsset
    let background: (any SpineRigAsset)?
}

@MainActor
protocol SpineRuntimeAdapter {
    var runtimeVersion: String { get }

    /// Loads the character and, when the profile names one, its background. Done once, then used for every view.
    func loadAssets(
        atlasURL: URL,
        skeletonURL: URL,
        lobbyProfile: LobbyInteractionProfile?,
        backgroundAtlasURL: URL?
    ) async throws -> SpineRuntimeAssets

    /// Builds one view from loaded assets. Each view has its own pose, tracks and camera.
    func makeView( // swiftlint:disable:this function_parameter_count
        assets: SpineRuntimeAssets,
        skeletonURL: URL,
        placement: SpinePlacement,
        viewportSize: CGSize,
        animation: String,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool,
        lobbyProfile: LobbyInteractionProfile?
    ) throws -> SpineRuntimeView
}

extension SpineRuntimeAdapter {
    /// Loads the files and builds a single view, for previews and thumbnails.
    func makeView(
        atlasURL: URL,
        skeletonURL: URL,
        placement: SpinePlacement,
        viewportSize: CGSize,
        animation: String = "",
        showsPointerMarker: Bool = false,
        debugOverlayEnabled: Bool = false,
        lobbyProfile: LobbyInteractionProfile? = nil,
        backgroundAtlasURL: URL? = nil
    ) async throws -> SpineRuntimeView {
        let assets = try await loadAssets(
            atlasURL: atlasURL,
            skeletonURL: skeletonURL,
            lobbyProfile: lobbyProfile,
            backgroundAtlasURL: backgroundAtlasURL
        )
        return try makeView(
            assets: assets,
            skeletonURL: skeletonURL,
            placement: placement,
            viewportSize: viewportSize,
            animation: animation,
            showsPointerMarker: showsPointerMarker,
            debugOverlayEnabled: debugOverlayEnabled,
            lobbyProfile: lobbyProfile
        )
    }
}

struct SpineAnimationInfo: Codable, Equatable, Identifiable {
    var name: String
    var duration: Double
    var id: String { name }
}

struct SpineAnimationMetadata {
    var animations: [SpineAnimationInfo]
    var interactionTargetBone: String?
    var defaultAnimation: String?
}

struct SpinePetInteraction {
    let petAnimation: String?
    let idleAnimation: String

    init(animations: [SpineAnimationInfo], selectedAnimation: String) {
        let normalized = animations.map { ($0, $0.name.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let petCandidates = normalized.filter { $0.1.contains("pat") && !$0.1.contains("end") }
        let endCandidate = normalized.first { $0.1.contains("patend") && $0.0.duration > 0.05 }
        let animatedPet = petCandidates.first { $0.0.duration > 0.05 }
        let selectedPet = animatedPet ?? endCandidate ?? petCandidates.first
        petAnimation = selectedPet?.0.name
        idleAnimation = animations.first { $0.name == selectedAnimation }?.name
            ?? normalized.first { $0.1.contains("idle") }?.0.name
            ?? selectedAnimation
    }
}

struct SpineRuntimeView {
    var view: NSView
    var metadata: SpineAnimationMetadata
}

@MainActor
enum SpineRuntimeRegistry {
    static func adapter(for skeletonURL: URL) throws -> any SpineRuntimeAdapter {
        switch try SpineFileDiagnostics.runtimeFamily(at: skeletonURL) {
        case "4.2": SpineRigAdapter<Spine42Backend>()
        case "4.3": SpineRigAdapter<Spine43Backend>()
        case let version:
            throw SpineVersionMismatch(
                message: "No Spine runtime is registered for export version \(version ?? "unknown").",
                userFacingMessage: "This Spine export version is not supported."
            )
        }
    }
}

/// Where a dragged rig bone heads, in its parent's local space (the profile stores positions in units of 100).
enum SpineDragRigFollow {
    /// `toParentLocal` converts a skeleton point into the parent bone's space; nil for a root bone.
    static func targetLocal(
        pointer: CGPoint,
        dragOrigin: CGPoint?,
        rig: LobbyInteractionProfile.DragRig,
        toParentLocal: ((CGPoint) -> CGPoint)?
    ) -> CGPoint {
        let pointerLocal = toParentLocal?(pointer) ?? pointer
        let originLocal = dragOrigin.map { toParentLocal?($0) ?? $0 } ?? pointerLocal
        if rig.gameObject.lowercased().contains("eye") {
            // The eye point itself follows the pointer; there is no drag-start delta.
            return CGPoint(
                x: min(rig.maxLocalPos.x, max(rig.minLocalPos.x, pointerLocal.x / 100)) * 100,
                y: min(rig.maxLocalPos.y, max(rig.minLocalPos.y, pointerLocal.y / 100)) * 100
            )
        }
        let deltaX = (pointerLocal.x - originLocal.x) / 100
        let deltaY = (pointerLocal.y - originLocal.y) / 100
        return CGPoint(
            x: min(
                rig.maxLocalPos.x,
                max(rig.minLocalPos.x, rig.origLocalPos.x + deltaX + rig.boneCenterOffset.x)
            ) * 100,
            y: min(
                rig.maxLocalPos.y,
                max(rig.minLocalPos.y, rig.origLocalPos.y + deltaY + rig.boneCenterOffset.y)
            ) * 100
        )
    }
}

struct SpinePlacement: Equatable {
    var scale: CGFloat = 1
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
}

struct SpineViewport {
    let size: CGSize

    // Assumption: the source scene uses an orthographic camera framed to the full display.
    // The resulting rectangle is the skeleton region shown, also used to map desktop pointer positions into rig space.

    func centeredBounds(
        minX: CGFloat,
        minY: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) -> CGRect {
        let viewportAspect = max(0.01, size.width / max(1, size.height))
        let artAspect = max(0.01, width / max(1, height))
        let contentFraction: CGFloat = 0.92
        let cameraWidth: CGFloat
        let cameraHeight: CGFloat
        if artAspect > viewportAspect {
            cameraWidth = max(1, width / contentFraction)
            cameraHeight = max(1, cameraWidth / viewportAspect)
        } else {
            cameraHeight = max(1, height / contentFraction)
            cameraWidth = max(1, cameraHeight * viewportAspect)
        }
        return CGRect(
            x: minX + (width - cameraWidth) / 2,
            y: minY + (height - cameraHeight) / 2,
            width: cameraWidth,
            height: cameraHeight
        )
    }
}

@MainActor
final class DesktopSpineWindow: NSWindow {
    /// Only touched on the main thread (init, close) and in deinit, when nothing else can reach the window.
    private nonisolated(unsafe) var occlusionObserver: NSObjectProtocol?

    init(screen: NSScreen, content: NSView) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        content.autoresizingMask = [.width, .height]
        contentView = content
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: self, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateRenderingPause() }
        }
    }

    deinit {
        removeOcclusionObserver()
    }

    override func close() {
        // A closed window stops listening now rather than whenever it is finally deallocated.
        removeOcclusionObserver()
        super.close()
    }

    private nonisolated func removeOcclusionObserver() {
        if let token = occlusionObserver {
            NotificationCenter.default.removeObserver(token)
            occlusionObserver = nil
        }
    }

    /// Stops the animation while the wallpaper is fully covered, for example by a full-screen app.
    private func updateRenderingPause() {
        NSLog("Desktop window occlusion visible=%d", occlusionState.contains(.visible) ? 1 : 0)
        (contentView as? SpineInteractionHostView)?.setPlayingAllowed(occlusionState.contains(.visible))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func handleDesktopPointer(screenPoint: CGPoint?, isPressed: Bool) {
        let localPoint = screenPoint.map { screenPoint in
            let windowPoint = CGPoint(x: screenPoint.x - frame.minX, y: screenPoint.y - frame.minY)
            return contentView?.convert(windowPoint, from: nil) ?? windowPoint
        }
        (contentView as? SpineInteractionHandling)?.movePointer(to: localPoint, isPressed: isPressed)
    }
}
