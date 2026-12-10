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
    private let clickOverlay = SpinePointerOverlayView(frame: .zero)
    private var placement: SpinePlacement
    private var showsPointerMarker: Bool
    private let baseCameraBounds: CGRect?
    private var appliedZoomOut: CGFloat = 1
    var onPointerMove: ((CGPoint?, Bool) -> Void)?

    init(
        content: NSView,
        placement: SpinePlacement,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool = false,
        cameraBounds: CGRect? = nil
    ) {
        baseCameraBounds = cameraBounds
        self.content = content
        self.placement = placement
        self.showsPointerMarker = showsPointerMarker
        super.init(frame: .zero)
        wantsLayer = true
        clickOverlay.wantsLayer = true
        clickOverlay.debugMode = debugOverlayEnabled
        clickOverlay.layer?.backgroundColor = NSColor.clear.cgColor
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

    /// How much larger than the host the content is rendered while shrunk, so art beyond the frame stays visible.
    /// Capped to bound the extra GPU work.
    private var zoomOut: CGFloat {
        guard baseCameraBounds != nil, content is SpineCameraAdjustable else { return 1 }
        return min(2, max(1, 1 / max(placement.scale, 0.001)))
    }

    override func layout() {
        super.layout()
        let zoomOut = zoomOut
        content.frame = CGRect(
            x: bounds.midX - bounds.width * zoomOut / 2,
            y: bounds.midY - bounds.height * zoomOut / 2,
            width: bounds.width * zoomOut,
            height: bounds.height * zoomOut
        )
        content.autoresizingMask = []
        if zoomOut != appliedZoomOut, let base = baseCameraBounds, let camera = content as? SpineCameraAdjustable {
            appliedZoomOut = zoomOut
            camera.setCameraBounds(CGRect(
                x: base.midX - base.width * zoomOut / 2,
                y: base.midY - base.height * zoomOut / 2,
                width: base.width * zoomOut,
                height: base.height * zoomOut
            ))
        }
        clickOverlay.frame = bounds
        clickOverlay.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        content.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        content.layer?.position = CGPoint(
            x: bounds.midX + placement.offsetX,
            y: bounds.midY - placement.offsetY
        )
        content.layer?.transform = CATransform3DMakeScale(placement.scale, placement.scale, 1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (content as? MTKView)?.isPaused = window == nil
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
            scale: placement.scale * zoomOut,
            offsetX: placement.offsetX,
            offsetY: placement.offsetY
        )
    }

    func updateDesktopPointerMarker(at normalizedPosition: CGPoint?) {
        guard showsPointerMarker else { return }
        clickOverlay.pointerLocation = normalizedPosition.map {
            CGPoint(x: $0.x * bounds.width, y: $0.y * bounds.height)
        }
    }

    private func spinePoint(fromHostPoint point: CGPoint) -> CGPoint {
        let scale = max(placement.scale, 0.001)
        let size = content.bounds.size
        let contentPoint = CGPoint(
            x: size.width / 2 + (point.x - bounds.midX - placement.offsetX) / scale,
            y: size.height / 2 + (point.y - bounds.midY + placement.offsetY) / scale
        )
        return CGPoint(x: contentPoint.x, y: size.height - contentPoint.y)
    }

    private func hostPoint(fromSpinePoint point: CGPoint) -> CGPoint {
        let size = content.bounds.size
        let appKitPoint = CGPoint(x: point.x, y: size.height - point.y)
        let scale = placement.scale
        return CGPoint(
            x: bounds.midX + (appKitPoint.x - size.width / 2) * scale + placement.offsetX,
            y: bounds.midY + (appKitPoint.y - size.height / 2) * scale - placement.offsetY
        )
    }
}
