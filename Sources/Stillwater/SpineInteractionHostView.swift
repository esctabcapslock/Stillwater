import AppKit
import MetalKit

@MainActor
protocol SpinePlacementUpdating: AnyObject {
    func updatePlacement(_ placement: SpinePlacement)
}

@MainActor
protocol SpineInteractionHandling: AnyObject {
    func movePointer(to position: CGPoint?, isPressed: Bool)
}

@MainActor
protocol SpineDesktopPointerMarkerUpdating: AnyObject {
    func updateDesktopPointerMarker(at normalizedPosition: CGPoint?)
}

/// Read and seek access to the current Spine animation, supplied by the runtime adapter.
struct SpinePlaybackAccess {
    let position: () -> (time: Double, duration: Double)?
    let seek: (Double) -> Void
}

/// A Spine view whose camera rectangle can change, so shrinking can reveal art beyond the original frame.
@MainActor
protocol SpineCameraAdjustable: AnyObject {
    func setCameraBounds(_ rect: CGRect)
}

@MainActor
protocol SpineDebugOverlayUpdating: AnyObject {
    func setDebugOverlayEnabled(_ enabled: Bool)
}

private typealias SpineInteractionHostFeatures = SpineDebugOverlayUpdating
    & SpineDesktopPointerMarkerUpdating & SpineInteractionHandling & SpinePlacementUpdating

struct SpineCapturePresentation {
    let scale: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat
}

@MainActor
final class SpineInteractionHostView: NSView, SpineInteractionHostFeatures {
    private let content: NSView
    private let background: NSView?
    private let clickOverlay = SpinePointerOverlayView(frame: .zero)
    private var placement: SpinePlacement
    private var showsPointerMarker: Bool
    private let baseCameraBounds: CGRect?
    private var appliedCamera: CGRect?
    var onPointerMove: ((CGPoint?, Bool) -> Void)?
    var playback: SpinePlaybackAccess?
    var firstFrame: FirstFrameSignal?

    init(
        content: NSView,
        placement: SpinePlacement,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool = false,
        cameraBounds: CGRect? = nil,
        background: NSView? = nil
    ) {
        baseCameraBounds = cameraBounds
        self.content = content
        self.background = background
        self.placement = placement
        self.showsPointerMarker = showsPointerMarker
        super.init(frame: .zero)
        wantsLayer = true
        clickOverlay.wantsLayer = true
        clickOverlay.debugMode = debugOverlayEnabled
        clickOverlay.layer?.backgroundColor = NSColor.clear.cgColor
        if let background { addSubview(background) }
        addSubview(content)
        addSubview(clickOverlay)
        clickOverlay.onPointerMove = { [weak self] (point: CGPoint?, isPressed: Bool) in
            guard let self else { return }
            if let point, self.showsPointerMarker {
                clickOverlay.pointerLocation = point
            }
            onPointerMove?(point.map(spinePoint(fromHostPoint:)), isPressed)
        }
    }

    required init?(coder _: NSCoder) { nil }

    func updatePlacement(_ placement: SpinePlacement) {
        self.placement = placement
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    /// The camera rectangle for the current placement. Scale and offset are expressed as camera changes,
    /// never as layer transforms, so everything outside the original frame is still drawn when shrinking.
    private func placedCamera(from base: CGRect) -> CGRect {
        let scale = max(placement.scale, 0.001)
        let width = base.width / scale
        let height = base.height / scale
        let unitsPerPoint = width / max(1, bounds.width)
        return CGRect(
            x: base.midX - width / 2 - placement.offsetX * unitsPerPoint,
            y: base.midY - height / 2 - placement.offsetY * unitsPerPoint,
            width: width,
            height: height
        )
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        background?.frame = bounds
        background?.autoresizingMask = [.width, .height]
        if let base = baseCameraBounds, let camera = content as? SpineCameraAdjustable {
            let rect = placedCamera(from: base)
            if rect != appliedCamera {
                appliedCamera = rect
                camera.setCameraBounds(rect)
                (background as? SpineCameraAdjustable)?.setCameraBounds(rect)
            }
        } else {
            content.wantsLayer = true
            content.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            content.layer?.position = CGPoint(x: bounds.midX + placement.offsetX, y: bounds.midY - placement.offsetY)
            content.layer?.transform = CATransform3DMakeScale(placement.scale, placement.scale, 1)
        }
        clickOverlay.frame = bounds
        clickOverlay.autoresizingMask = [.width, .height]
    }

    /// True while the user has paused playback; rendering stays stopped even when the window becomes visible.
    private(set) var isUserPaused = false

    func setPlaybackPaused(_ paused: Bool) {
        isUserPaused = paused
        setRenderingAllowed(window != nil)
    }

    /// Starts or stops drawing the character and its background; stays stopped while the user has paused.
    func setRenderingAllowed(_ allowed: Bool) {
        let on = allowed && !isUserPaused
        for view in [background, content].compactMap({ $0 }) {
            if let spineView = view as? SpineRenderToggling {
                spineView.isRendering = on
            } else {
                (view as? MTKView)?.isPaused = !on
            }
        }
    }

    /// Caps the frame rate below the user's setting, or restores the setting when `limit` is nil.
    func setFrameRateLimit(_ limit: Int?) {
        let rate = min(SpineRenderingSettings.frameRate, limit ?? .max)
        let views = [background, content].compactMap { $0 as? MTKView }
        for view in views where view.preferredFramesPerSecond != rate {
            view.preferredFramesPerSecond = rate
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setRenderingAllowed(window != nil)
        NSLog("Spine host moved to window: %@ frame=%@", String(window != nil), NSStringFromRect(frame))
    }

    func movePointer(to position: CGPoint?, isPressed: Bool) {
        if let position, showsPointerMarker {
            clickOverlay.pointerLocation = position
        }
        onPointerMove?(position.map(spinePoint(fromHostPoint:)), isPressed)
    }

    func updateTouchResult(hit: Bool, detail: String, outline: [CGPoint]) {
        clickOverlay.touchResult = (hit, detail)
        clickOverlay.touchOutline = outline.map(hostPoint(fromSpinePoint:))
    }

    func updateColliderOverlays(_ shapes: [SpineColliderDebugShape]) {
        clickOverlay.colliderOverlays = shapes.map { shape in
            SpineColliderDebugShape(
                name: shape.name,
                points: shape.points.map(hostPoint(fromSpinePoint:)),
                isHit: shape.isHit,
                depth: shape.depth
            )
        }
    }

    func updateRigTargetMarker(at point: CGPoint?, detail: String) {
        clickOverlay.rigTargetLocation = point.map(hostPoint(fromSpinePoint:))
        clickOverlay.rigTargetDetail = detail
    }

    func setDebugOverlayEnabled(_ enabled: Bool) {
        showsPointerMarker = enabled
        clickOverlay.debugMode = enabled
    }

    var capturePresentation: SpineCapturePresentation {
        SpineCapturePresentation(
            scale: 1,
            offsetX: 0,
            offsetY: 0
        )
    }

    func updateDesktopPointerMarker(at normalizedPosition: CGPoint?) {
        guard showsPointerMarker else { return }
        clickOverlay.pointerLocation = normalizedPosition.map {
            CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.height)
        }
    }

    private func spinePoint(fromHostPoint point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func hostPoint(fromSpinePoint point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }
}
