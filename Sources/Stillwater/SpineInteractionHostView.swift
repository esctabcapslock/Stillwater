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
    private let renderEnvelopeScale: CGFloat
    var onPointerMove: ((CGPoint?, Bool) -> Void)?

    init(
        content: NSView,
        placement: SpinePlacement,
        showsPointerMarker: Bool,
        debugOverlayEnabled: Bool = false,
        renderEnvelopeScale: CGFloat = 1
    ) {
        self.content = content
        self.placement = placement
        self.showsPointerMarker = showsPointerMarker
        self.renderEnvelopeScale = max(1, renderEnvelopeScale)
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

    override func layout() {
        super.layout()
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        clickOverlay.frame = bounds
        clickOverlay.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        content.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        content.layer?.position = CGPoint(
            x: bounds.midX + placement.offsetX,
            y: bounds.midY - placement.offsetY
        )
        let effectiveScale = renderEnvelopeScale * placement.scale
        content.layer?.transform = CATransform3DMakeScale(effectiveScale, effectiveScale, 1)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (content as? MTKView)?.isPaused = window == nil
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
                isHit: shape.isHit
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
            scale: renderEnvelopeScale * placement.scale,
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
        let scale = max(renderEnvelopeScale * placement.scale, 0.001)
        let contentPoint = CGPoint(
            x: bounds.midX + (point.x - bounds.midX - placement.offsetX) / scale,
            y: bounds.midY + (point.y - bounds.midY + placement.offsetY) / scale
        )
        return CGPoint(
            x: contentPoint.x,
            y: bounds.height - contentPoint.y
        )
    }

    private func hostPoint(fromSpinePoint point: CGPoint) -> CGPoint {
        let appKitPoint = CGPoint(x: point.x, y: bounds.height - point.y)
        let scale = renderEnvelopeScale * placement.scale
        return CGPoint(
            x: bounds.midX + (appKitPoint.x - bounds.midX) * scale + placement.offsetX,
            y: bounds.midY + (appKitPoint.y - bounds.midY) * scale - placement.offsetY
        )
    }
}
