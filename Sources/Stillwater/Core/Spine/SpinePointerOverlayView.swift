import AppKit

struct SpineColliderDebugShape {
    let name: String
    let points: [CGPoint]
    let isHit: Bool
    var depth: Int = 0
}

@MainActor
final class SpinePointerOverlayView: NSView {
    var debugMode = false {
        didSet { needsDisplay = true }
    }

    var onPointerMove: ((CGPoint?, Bool) -> Void)?
    var pointerLocation: CGPoint? {
        didSet { needsDisplay = true }
    }

    var touchResult: (hit: Bool, detail: String)? {
        didSet { needsDisplay = true }
    }

    var touchOutline: [CGPoint] = [] {
        didSet { needsDisplay = true }
    }

    var colliderOverlays: [SpineColliderDebugShape] = [] {
        didSet { needsDisplay = true }
    }

    var rigTargetLocation: CGPoint? {
        didSet { needsDisplay = true }
    }

    var rigTargetDetail = "" {
        didSet { needsDisplay = true }
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(point) ? self : nil
    }

    override func mouseMoved(with event: NSEvent) {
        pointerLocation = convert(event.locationInWindow, from: nil)
        onPointerMove?(pointerLocation, false)
    }

    override func mouseDown(with event: NSEvent) {
        onPointerMove?(convert(event.locationInWindow, from: nil), true)
    }

    override func mouseDragged(with event: NSEvent) {
        onPointerMove?(convert(event.locationInWindow, from: nil), true)
    }

    override func mouseUp(with event: NSEvent) {
        onPointerMove?(convert(event.locationInWindow, from: nil), false)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard debugMode else { return }
        drawColliderOverlays()
        drawTouchOutline()
        drawRigTarget()
        guard let pointerLocation else { return }
        let insetBounds = bounds.insetBy(dx: 14, dy: 14)
        let markerCenter = CGPoint(
            x: min(max(pointerLocation.x, insetBounds.minX), insetBounds.maxX),
            y: min(max(pointerLocation.y, insetBounds.minY), insetBounds.maxY)
        )
        let outside = !bounds.contains(pointerLocation)
        let diameter: CGFloat = 22
        let markerRect = CGRect(
            x: markerCenter.x - diameter / 2,
            y: markerCenter.y - diameter / 2,
            width: diameter,
            height: diameter
        )
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(ovalIn: markerRect).fill()
        NSColor.systemOrange.setStroke()
        let outline = NSBezierPath(ovalIn: markerRect.insetBy(dx: 1, dy: 1))
        outline.lineWidth = 3
        outline.stroke()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: markerCenter.x - 3, y: markerCenter.y - 3, width: 6, height: 6)).fill()

        if let touchResult {
            let resultColor = touchResult.hit ? NSColor.systemGreen : NSColor.systemRed
            resultColor.setStroke()
            let hitRing = NSBezierPath(ovalIn: markerRect.insetBy(dx: -7, dy: -7))
            hitRing.lineWidth = 3
            hitRing.stroke()
            let label = "\(touchResult.hit ? "HIT" : "MISS") · \(touchResult.detail)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: resultColor
            ]
            label.draw(at: CGPoint(x: markerCenter.x + 16, y: markerCenter.y + 15), withAttributes: attributes)
        }

        if outside {
            drawOutsideIndicator(toward: pointerLocation, from: markerCenter)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.systemOrange
            ]
            ("OUTSIDE PREVIEW" as NSString).draw(at: CGPoint(x: 8, y: 8), withAttributes: attributes)
        }
    }

    private func drawColliderOverlays() {
        for shape in colliderOverlays.sorted(by: { $0.depth < $1.depth }) where shape.points.count >= 3 {
            let path = NSBezierPath()
            path.move(to: shape.points[0])
            shape.points.dropFirst().forEach { path.line(to: $0) }
            path.close()
            let color = shape.isHit ? NSColor.systemGreen : NSColor.systemOrange
            color.withAlphaComponent(0.08).setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 6
            path.stroke()
            color.setStroke()
            path.lineWidth = 2.5
            path.stroke()
            let center = CGPoint(
                x: shape.points.map(\.x).reduce(0, +) / CGFloat(shape.points.count),
                y: shape.points.map(\.y).reduce(0, +) / CGFloat(shape.points.count)
            )
            let centerMarker = NSBezierPath(
                ovalIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
            )
            NSColor.black.setFill()
            centerMarker.fill()
            color.setStroke()
            centerMarker.lineWidth = 2
            centerMarker.stroke()
            let labelX = min(max(center.x + 8, bounds.minX + 4), bounds.maxX - 100)
            let labelY = min(max(center.y + 8, bounds.minY + 4), bounds.maxY - 20)
            (shape.name as NSString).draw(
                at: CGPoint(x: labelX, y: labelY),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                    .foregroundColor: color
                ]
            )
        }
    }

    private func drawTouchOutline() {
        guard touchOutline.count >= 3 else { return }
        let path = NSBezierPath()
        path.move(to: touchOutline[0])
        touchOutline.dropFirst().forEach { path.line(to: $0) }
        path.close()
        NSColor.systemYellow.withAlphaComponent(0.18).setFill()
        path.fill()
        NSColor.systemYellow.setStroke()
        path.lineWidth = 2
        path.stroke()
    }

    private func drawRigTarget() {
        guard let rigTargetLocation else { return }
        let size: CGFloat = 18
        let marker = CGRect(
            x: rigTargetLocation.x - size / 2,
            y: rigTargetLocation.y - size / 2,
            width: size,
            height: size
        )
        NSColor.systemCyan.setStroke()
        let ring = NSBezierPath(ovalIn: marker)
        ring.lineWidth = 3
        ring.stroke()
        let crosshair = NSBezierPath()
        crosshair.move(to: CGPoint(x: rigTargetLocation.x - 13, y: rigTargetLocation.y))
        crosshair.line(to: CGPoint(x: rigTargetLocation.x + 13, y: rigTargetLocation.y))
        crosshair.move(to: CGPoint(x: rigTargetLocation.x, y: rigTargetLocation.y - 13))
        crosshair.line(to: CGPoint(x: rigTargetLocation.x, y: rigTargetLocation.y + 13))
        crosshair.lineWidth = 2
        crosshair.stroke()
        let label = "RIG TARGET · \(rigTargetDetail)" as NSString
        label.draw(
            at: CGPoint(x: rigTargetLocation.x + 14, y: rigTargetLocation.y - 26),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.systemCyan
            ]
        )
    }

    private func drawOutsideIndicator(toward point: CGPoint, from center: CGPoint) {
        let vector = CGVector(dx: point.x - center.x, dy: point.y - center.y)
        let length = max(hypot(vector.dx, vector.dy), 1)
        let direction = CGVector(dx: vector.dx / length, dy: vector.dy / length)
        let tip = CGPoint(x: center.x + direction.dx * 12, y: center.y + direction.dy * 12)
        let base = CGPoint(x: center.x + direction.dx * 3, y: center.y + direction.dy * 3)
        let arrow = NSBezierPath()
        arrow.move(to: base)
        arrow.line(to: tip)
        arrow.line(to: CGPoint(
            x: tip.x - direction.dx * 5 - direction.dy * 4,
            y: tip.y - direction.dy * 5 + direction.dx * 4
        ))
        arrow.move(to: tip)
        arrow.line(to: CGPoint(
            x: tip.x - direction.dx * 5 + direction.dy * 4,
            y: tip.y - direction.dy * 5 - direction.dx * 4
        ))
        arrow.lineWidth = 2
        NSColor.systemOrange.setStroke()
        arrow.stroke()
    }
}
