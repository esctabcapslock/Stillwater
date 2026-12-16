import AppKit

@MainActor
final class AspectRatioPreviewContainer: NSView {
    private(set) var content: NSView
    var placement: SpinePlacement
    var referenceSize: CGSize

    init(content: NSView, placement: SpinePlacement, referenceSize: CGSize) {
        self.content = content
        self.placement = placement
        self.referenceSize = referenceSize
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        setContent(content)
    }

    required init?(coder _: NSCoder) { nil }

    func setContent(_ content: NSView) {
        self.content.removeFromSuperview()
        self.content = content
        addSubview(content)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let safeAspect = max(0.01, referenceSize.width / max(1, referenceSize.height))
        let size = CGSize(
            width: max(bounds.width, bounds.height * safeAspect),
            height: max(bounds.height, bounds.width / safeAspect)
        )
        content.frame = CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        let placementScale = size.width / max(1, referenceSize.width)
        (content as? SpinePlacementUpdating)?.updatePlacement(SpinePlacement(
            scale: placement.scale,
            offsetX: placement.offsetX * placementScale,
            offsetY: placement.offsetY * placementScale
        ))
    }
}
